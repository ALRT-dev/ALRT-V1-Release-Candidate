import crypto from "crypto";
import type {
  FamilyCheckInStatus,
  FamilyMember,
  FamilyPlaceIcon,
  FamilyRole,
  FamilyScheduledCheckInMode,
  FamilySharingLevel,
  FamilySosResponseType,
} from "@prisma/client";
import prisma from "../utils/prisma_client.util.js";
import { convertLatLngToAddress } from "./google_map.service.js";
import { HttpError } from "../models/http_error.js";
import { SocketEvent } from "../models/socket_event_types.js";
import { PushNotificationType } from "../models/push_notification_types.js";
import { sendSocketEventToUsers } from "./socket.service.js";
import {
  claimHazardPushRecipients,
  sendPushNotificationToUser,
} from "./notification.service.js";
import {
  awardFamilyJoined,
  awardSavedPlace,
} from "./xp_ledger.service.js";
import {
  assertConnectionAccess,
  assertSponsoredCapacity,
  defaultCirclePlan,
  getConnectionAccess,
  getGroupCoverage,
  type ConnectionAccess,
  type GroupCoverage,
} from "./entitlement.service.js";

const INVITE_CODE_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"; // no 0/O/1/I/L
// Hard cap for an individually funded group: nobody can go over it, and a
// child takes a seat like anyone else. Sponsored groups use their plan's 6/20/50.
const DEFAULT_MAX_MEMBERS = 20;

// ---------------------------------------------------------------------------
// Geo helpers
// ---------------------------------------------------------------------------

/** Great-circle distance between two points in kilometres. */
export const haversineKm = (
  lat1: number,
  lng1: number,
  lat2: number,
  lng2: number,
): number => {
  const toRad = (deg: number) => (deg * Math.PI) / 180;
  const R = 6371;
  const dLat = toRad(lat2 - lat1);
  const dLng = toRad(lng2 - lng1);
  const a =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLng / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(a));
};

/**
 * Reduces a full reverse-geocoded address to a short suburb-level label,
 * e.g. "123 Macquarie Dr, Eleebana NSW 2282, Australia" -> "Eleebana".
 */
export const toSuburbLabel = (formattedAddress: string): string => {
  const parts = formattedAddress.split(",").map((p) => p.trim());
  const locality = parts.length >= 2 ? parts[1]! : parts[0]!;
  // Strip trailing state + postcode ("Eleebana NSW 2282" -> "Eleebana")
  return locality.replace(/\s+[A-Z]{2,3}\s+\d{4}$/, "").trim() || locality;
};

// ---------------------------------------------------------------------------
// Membership lookups & serialization
// ---------------------------------------------------------------------------

/**
 * Returns the user's family membership (with circle), or null.
 *
 * With [circleId] the membership in that specific circle is returned;
 * without it the user's first (oldest) membership is the default, which
 * keeps every single-circle client working unchanged.
 */
export const getMembershipForUser = async (
  userId: string,
  circleId?: string,
) => {
  return prisma.familyMember.findFirst({
    where: { userId, ...(circleId && { circleId }) },
    orderBy: { createdAt: "asc" },
    include: { circle: true },
  });
};

/** Returns the user's membership or throws 404 if they have no circle. */
export const requireMembership = async (userId: string, circleId?: string) => {
  const membership = await getMembershipForUser(userId, circleId);
  if (!membership) {
    throw new HttpError(
      404,
      circleId
        ? "You are not a member of this circle"
        : "You are not part of a family circle yet",
    );
  }
  return membership;
};

type MemberWithUser = FamilyMember & {
  user: { id: string; name: string | null; profilePictureUrl: string | null };
};

/**
 * Identity-only projection of a member for payloads where a member "rides
 * along" (check-ins, scheduled check-ins, SOS events and responses). It
 * deliberately carries no location, battery, movement or place fields, so a
 * nested member row can never bypass serializeMember's sharing-level and
 * expiry filtering. Everything the app's FamilyMemberSnippet parser reads
 * (id, nickname, user.id/name/profilePictureUrl) is here.
 */
const memberIdentitySelect = {
  id: true,
  userId: true,
  circleId: true,
  nickname: true,
  photoUrl: true,
  colorHex: true,
  role: true,
  sharingLevel: true,
  user: { select: { id: true, name: true, profilePictureUrl: true } },
} as const;

/** How long a check-in's own coordinates stay readable (matches SNAPSHOT_TTL). */
const CHECK_IN_LOCATION_TTL_MS = 60 * 60 * 1000;

/**
 * Serializes a member for other circle members, honouring the member's own
 * sharing level. `forSelf` bypasses filtering so users always see their own
 * full state.
 */
export const serializeMember = (
  member: MemberWithUser,
  { forSelf = false }: { forSelf?: boolean } = {},
) => {
  const base = {
    id: member.id,
    userId: member.userId,
    name: member.nickname || member.user.name || "Family member",
    profilePictureUrl: member.photoUrl || member.user.profilePictureUrl,
    colorHex: member.colorHex,
    role: member.role,
    sharingLevel: member.sharingLevel,
    lastCheckInAt: member.lastCheckInAt,
    createdAt: member.createdAt,
  };

  // Snapshots expire: past their TTL they are hidden from everyone,
  // including the member themself (the app re-shares on demand).
  const snapshotIsLive =
    member.locationExpiresAt != null && member.locationExpiresAt > new Date();

  const shareLocation =
    snapshotIsLive &&
    (forSelf ||
      member.sharingLevel === "precise" ||
      member.sharingLevel === "approximate");
  const sharePreciseCoords =
    snapshotIsLive && (forSelf || member.sharingLevel === "precise");

  return {
    ...base,
    latitude: sharePreciseCoords ? member.latitude : null,
    longitude: sharePreciseCoords ? member.longitude : null,
    locationLabel: shareLocation ? member.locationLabel : null,
    locationUpdatedAt: shareLocation ? member.locationUpdatedAt : null,
    locationExpiresAt: shareLocation ? member.locationExpiresAt : null,
    locationSharedVia: shareLocation ? member.locationSharedVia : null,
    batteryLevel: shareLocation ? member.batteryLevel : null,
    isMoving: shareLocation ? member.isMoving : false,
    currentPlaceId: shareLocation ? member.currentPlaceId : null,
  };
};

// ---------------------------------------------------------------------------
// Circle notifications (push + socket to every member except excluded)
// ---------------------------------------------------------------------------

export const getCircleUserIds = async (
  circleId: string,
  excludeMemberIds: string[] = [],
  onlyMemberIds?: string[],
): Promise<string[]> => {
  const members = await prisma.familyMember.findMany({
    where: {
      circleId,
      id: {
        notIn: excludeMemberIds,
        ...(onlyMemberIds ? { in: onlyMemberIds } : {}),
      },
    },
    select: { userId: true },
  });
  return members.map((m) => m.userId);
};

/** Socket + push to an explicit set of users (e.g. one SOS's audience). */
const notifyUsers = async ({
  userIds,
  title,
  body,
  data,
  type,
  socketEvent,
  socketData,
}: {
  userIds: string[];
  title: string;
  body: string;
  data: object;
  type: PushNotificationType;
  socketEvent: SocketEvent;
  socketData: any;
}) => {
  const unique = [...new Set(userIds)];
  if (unique.length === 0) return;
  sendSocketEventToUsers({ userIds: unique, event: socketEvent, data: socketData });
  await Promise.allSettled(
    unique.map((userId) =>
      sendPushNotificationToUser({ userId, title, body, data, type }),
    ),
  );
};

export const notifyCircle = async ({
  circleId,
  excludeMemberIds = [],
  onlyMemberIds,
  title,
  body,
  data,
  type,
  urgent,
  collapseKey,
  hazardEvent,
  socketEvent,
  socketData,
}: {
  circleId: string;
  excludeMemberIds?: string[];
  /** When set, only these members (still minus excludeMemberIds) hear it. */
  onlyMemberIds?: string[];
  title?: string;
  body?: string;
  data?: object;
  type?: PushNotificationType;
  /** Urgent channel on Android, time-sensitive on iOS (SOS, needs help). */
  urgent?: boolean;
  /** Tray key so a repeated copy of one event replaces, never stacks. */
  collapseKey?: string;
  /**
   * For pushes about a public hazard: one push per person per hazard
   * event across this and the saved-area path (see
   * claimHazardPushRecipients). The socket event still reaches everyone.
   */
  hazardEvent?: { hazardId: string; eventKey: string };
  socketEvent?: SocketEvent;
  socketData?: any;
}) => {
  const userIds = await getCircleUserIds(
    circleId,
    excludeMemberIds,
    onlyMemberIds,
  );
  if (userIds.length === 0) return;

  if (socketEvent) {
    sendSocketEventToUsers({
      userIds,
      event: socketEvent,
      data: socketData ?? data ?? {},
    });
  }

  if (title && body && type) {
    const pushUserIds = hazardEvent
      ? await claimHazardPushRecipients(
          hazardEvent.hazardId,
          hazardEvent.eventKey,
          userIds,
        )
      : userIds;
    await Promise.allSettled(
      pushUserIds.map((userId) =>
        sendPushNotificationToUser({
          userId,
          title,
          body,
          data: data ?? {},
          type,
          ...(urgent !== undefined && { urgent }),
          ...(collapseKey && { collapseKey }),
        }),
      ),
    );
  }
};

// ---------------------------------------------------------------------------
// Circle CRUD
// ---------------------------------------------------------------------------

// V1 access model (master spec 28 Sep 2026) replaces the old seat model
// (8 seats across 4 owned circles, guests free). There is no commercial
// limit on how many groups anyone joins or hosts, and no seats: a
// sponsored group counts every person in it against its own 6/20/50
// capacity (entitlement.service), and an individually funded group needs
// each active participant to hold Individual. What remains here is a
// purely technical anti-abuse ceiling on groups one account can create,
// set far above any real use so it never acts as a plan limit.
const MAX_CREATED_CIRCLES_ABUSE_CEILING = 100;

/** An ask to check in is "open" for this long; after that it is history. */
const CHECK_IN_ASK_FRESH_MS = 24 * 60 * 60 * 1000;

/**
 * Days a circle without a host keeps everything working before host-only
 * administration (invites, circle settings) locks. Core safety — SOS,
 * check-ins, journeys, the member list — is never gated on this, at any
 * point: only who can invite people or change circle rules is affected,
 * and only once this window has passed.
 */
const HOST_TRANSITION_GRACE_DAYS = 7;

export interface HostTransitionState {
  /** True once the circle has no current host. */
  active: boolean;
  /**
   * Only `owner_left` is produced now. `entitlement_lapsed` stays in the
   * type for old app builds: under the V1 model a host's personal plan
   * lapsing pauses only that person's own paid participation, never the
   * group or its hosting.
   */
  reason: "owner_left" | "entitlement_lapsed" | null;
  /** When the transition began, for display — null when not active. */
  startedAt: Date | null;
  /** Display name of the departed/lapsed host, when known. */
  hostName: string | null;
  /** Days left before host-admin actions lock — 0 once locked. */
  daysLeft: number;
  /** True once HOST_TRANSITION_GRACE_DAYS has passed unresolved. */
  locked: boolean;
}

const NOT_IN_TRANSITION: HostTransitionState = {
  active: false,
  reason: null,
  startedAt: null,
  hostName: null,
  daysLeft: HOST_TRANSITION_GRACE_DAYS,
  locked: false,
};

/**
 * The circle's host-transition state, computed fresh every time rather than
 * trusted from a stale flag — this is the single source of truth used by
 * the hub banner, take-over eligibility, and the host-admin lock.
 *
 * A circle ends up here when the owner left the circle or their account
 * was deleted. `hostTransitionStartedAt`/`hostTransitionHostName` on the
 * circle record are the only trace of this, since the owner's FamilyMember
 * row is gone. Billing never starts a host transition (V1 access model).
 */
export const getHostTransitionState = async (
  circleId: string,
): Promise<HostTransitionState> => {
  const circle = await prisma.familyCircle.findUnique({
    where: { id: circleId },
    select: {
      hostTransitionStartedAt: true,
      hostTransitionHostName: true,
    },
  });
  if (!circle) return NOT_IN_TRANSITION;

  const host = await prisma.familyMember.findFirst({
    where: { circleId, role: "owner" },
    select: { id: true },
  });

  let startedAt: Date | null = null;
  let reason: HostTransitionState["reason"] = null;
  let hostName: string | null = null;

  if (circle.hostTransitionStartedAt) {
    startedAt = circle.hostTransitionStartedAt;
    reason = "owner_left";
    hostName = circle.hostTransitionHostName;
  } else if (!host) {
    // No owner row and no recorded start time — data predating this
    // feature, or a direct DB edit. Anchor to now rather than leaving the
    // transition permanently undated.
    startedAt = new Date();
    reason = "owner_left";
  }

  if (!startedAt) return NOT_IN_TRANSITION;

  const elapsedDays =
    (Date.now() - startedAt.getTime()) / (24 * 60 * 60 * 1000);
  return {
    active: true,
    reason,
    startedAt,
    hostName,
    daysLeft: Math.max(0, Math.ceil(HOST_TRANSITION_GRACE_DAYS - elapsedDays)),
    locked: elapsedDays > HOST_TRANSITION_GRACE_DAYS,
  };
};

/** Starts the host-transition window if it isn't already running. */
const ensureHostTransitionStarted = async (
  circleId: string,
  hostName: string | null,
) => {
  await prisma.familyCircle.updateMany({
    where: { id: circleId, hostTransitionStartedAt: null },
    data: { hostTransitionStartedAt: new Date(), hostTransitionHostName: hostName },
  });
};

/** Throws when the circle's host-transition window has run out unresolved. */
export const assertHostAdminNotLocked = async (circleId: string) => {
  const state = await getHostTransitionState(circleId);
  if (state.locked) {
    throw new HttpError(
      403,
      "This circle needs a new host before invites or circle settings can " +
        "change. SOS, check-ins and journeys still work for everyone.",
    );
  }
};

export const createCircle = async (userId: string, name: string) => {
  // V1: creating a group is free. A group starts individually funded (each
  // participant needs Individual for the connection features) and its host
  // can later cover it with a Family/Group plan, which needs the group to
  // exist first so it can be chosen before checkout. The paid gates are on
  // the features themselves (assertConnectionAccess), per person.
  const createdCircles = await prisma.familyCircle.count({
    where: { createdById: userId },
  });
  if (createdCircles >= MAX_CREATED_CIRCLES_ABUSE_CEILING) {
    throw new HttpError(
      429,
      "You've created a lot of groups. Remove one you no longer use, or contact support.",
    );
  }

  return prisma.familyCircle.create({
    data: {
      name,
      createdById: userId,
      fundingMode: "individual",
      // Legacy field kept for old app builds; access is computed by
      // entitlement.service, never read from here.
      plan: defaultCirclePlan(),
      maxMembers: DEFAULT_MAX_MEMBERS,
      members: {
        create: { userId, role: "owner" },
      },
    },
    include: { members: true },
  });
};

/** The user's circles with their role and member counts, oldest first. */
export const listCirclesForUser = async (userId: string) => {
  const memberships = await prisma.familyMember.findMany({
    where: { userId },
    orderBy: { createdAt: "asc" },
    include: {
      circle: { include: { _count: { select: { members: true } } } },
    },
  });

  // V1 access model: per-group funding, capacity and this person's own
  // connection access, so the hub can say who covers which group.
  const coverageByCircle = new Map<string, GroupCoverage>();
  const accessByCircle = new Map<string, ConnectionAccess>();
  for (const m of memberships) {
    coverageByCircle.set(m.circleId, await getGroupCoverage(m.circleId));
    accessByCircle.set(m.circleId, await getConnectionAccess(userId, m.circleId));
  }

  // One-glance state per group, so the hub can say "2 of 3 · waiting on
  // Amy" or "SOS live · Tom" for groups that are NOT open, not just the
  // one whose members are loaded. Names and times only - never a location
  // (backend/CLAUDE.md: location leaves a phone only by the owner's
  // action, and this list is read constantly).
  const circleIds = memberships.map((m) => m.circleId);
  const dayAgo = new Date(Date.now() - 24 * 60 * 60 * 1000);
  const myMemberIds = memberships.map((m) => m.id);
  const [allMembers, openAsks, latestAsks, activeSos] = await Promise.all([
    prisma.familyMember.findMany({
      where: { circleId: { in: circleIds } },
      select: {
        id: true,
        circleId: true,
        nickname: true,
        lastCheckInAt: true,
        user: { select: { name: true } },
      },
      orderBy: { createdAt: "asc" },
    }),
    // Asks from the last day that could be waiting on me, so the hub can
    // say "Weekend Crew · 1 request" for a circle that is not open.
    // Who asked and when only.
    prisma.familyCheckInRequest.findMany({
      where: {
        circleId: { in: circleIds },
        createdAt: { gt: dayAgo },
        requestedById: { notIn: myMemberIds },
        OR: [
          { targetMemberIds: { isEmpty: true } },
          { targetMemberIds: { hasSome: myMemberIds } },
        ],
      },
      select: { circleId: true, createdAt: true, targetMemberIds: true },
    }),
    // The asks that concern me per group (everyone, me, or sent by me),
    // newest first: the newest is what the open hub's CheckInRoll reads
    // as latestCheckInRequest, so the tile measures against the same ask.
    prisma.familyCheckInRequest.findMany({
      where: {
        circleId: { in: circleIds },
        createdAt: { gt: new Date(Date.now() - CHECK_IN_ASK_FRESH_MS) },
        OR: [
          { targetMemberIds: { isEmpty: true } },
          { targetMemberIds: { hasSome: myMemberIds } },
          { requestedById: { in: myMemberIds } },
        ],
      },
      select: {
        circleId: true,
        createdAt: true,
        targetMemberIds: true,
        requestedById: true,
      },
      orderBy: { createdAt: "desc" },
    }),
    prisma.familySosEvent.findMany({
      where: {
        circleId: { in: circleIds },
        status: "active",
        AND: [sosVisibleTo(userId), sosNotLapsed()],
      },
      select: {
        id: true,
        circleId: true,
        memberId: true,
        createdAt: true,
        liveUntil: true,
        member: {
          select: { nickname: true, user: { select: { name: true } } },
        },
      },
      orderBy: { createdAt: "desc" },
    }),
  ]);
  // Same reading as the app's CheckInRoll. With a fresh ask: the person
  // who asked counts as answered and is never waited on; someone asked
  // (everyone, or named in targetMemberIds) has answered only by checking
  // in after the ask; someone the ask did not name is never waited on.
  // Without an ask: checked in within the last day.
  const latestAskByCircle = new Map<string, (typeof latestAsks)[number]>();
  for (const ask of latestAsks) {
    if (!latestAskByCircle.has(ask.circleId)) latestAskByCircle.set(ask.circleId, ask);
  }
  const checkedInByCircle = new Map<string, number>();
  const waitingOnByCircle = new Map<string, string[]>();
  for (const m of allMembers) {
    const name = m.nickname || m.user.name || "Family member";
    const ask = latestAskByCircle.get(m.circleId);
    const checkedInToday = !!m.lastCheckInAt && m.lastCheckInAt > dayAgo;
    const asked =
      !!ask &&
      m.id !== ask.requestedById &&
      (ask.targetMemberIds.length === 0 || ask.targetMemberIds.includes(m.id));
    const answered = !ask
      ? checkedInToday
      : m.id === ask.requestedById
        ? true
        : asked
          ? !!m.lastCheckInAt && m.lastCheckInAt > ask.createdAt
          : checkedInToday;
    if (answered) {
      checkedInByCircle.set(
        m.circleId,
        (checkedInByCircle.get(m.circleId) ?? 0) + 1,
      );
    } else if (ask && asked) {
      // Nobody is ever "waiting" without a real ask (product owner,
      // 12 Oct 2026): silence is not an outstanding task.
      waitingOnByCircle.set(m.circleId, [
        ...(waitingOnByCircle.get(m.circleId) ?? []),
        name,
      ]);
    }
  }
  // An ask is still owed when I have not checked in since it was made.
  const pendingAsksByCircle = new Map<string, number>();
  for (const membership of memberships) {
    const mine = openAsks.filter(
      (ask) =>
        ask.circleId === membership.circleId &&
        (ask.targetMemberIds.length === 0 ||
          ask.targetMemberIds.includes(membership.id)) &&
        (!membership.lastCheckInAt || membership.lastCheckInAt < ask.createdAt),
    );
    pendingAsksByCircle.set(membership.circleId, mine.length);
  }
  const sosByCircle = new Map<
    string,
    { id: string; memberId: string; memberName: string; createdAt: Date; liveUntil: Date }
  >();
  for (const sos of activeSos) {
    // Newest first, so the first one seen per circle is the latest. A
    // running SOS always has its sender (leaving ends it first).
    if (sosByCircle.has(sos.circleId) || !sos.memberId || !sos.member) continue;
    sosByCircle.set(sos.circleId, {
      id: sos.id,
      memberId: sos.memberId,
      memberName: sos.member.nickname || sos.member.user.name || "Family member",
      createdAt: sos.createdAt,
      liveUntil: sosExpiresAt(sos),
    });
  }

  return memberships.map((membership) => ({
    circleId: membership.circleId,
    name: membership.circle.name,
    plan: membership.circle.plan,
    themeColor: membership.circle.themeColor,
    photoUrl: membership.circle.photoUrl,
    role: membership.role,
    myMemberId: membership.id,
    memberCount: membership.circle._count.members,
    // Deprecated (old seat model): now simply the number of people.
    seatCount: membership.circle._count.members,
    fundingMode: coverageByCircle.get(membership.circleId)?.fundingMode ?? "individual",
    capacity: coverageByCircle.get(membership.circleId)?.capacity ?? null,
    sponsorshipLive: coverageByCircle.get(membership.circleId)?.sponsorship?.live ?? false,
    connectionAccess: accessByCircle.get(membership.circleId) ?? null,
    isOwned: membership.circle.createdById === userId,
    joinedAt: membership.createdAt,
    checkedInCount: checkedInByCircle.get(membership.circleId) ?? 0,
    waitingOn: waitingOnByCircle.get(membership.circleId) ?? [],
    pendingCheckInRequests: pendingAsksByCircle.get(membership.circleId) ?? 0,
    activeSos: sosByCircle.get(membership.circleId) ?? null,
  }));
};

/** Full circle payload for the family hub screen. */
export const getCircleForUser = async (userId: string, circleId?: string) => {
  const membership = await getMembershipForUser(userId, circleId);
  if (!membership) return null;

  const circle = await prisma.familyCircle.findUnique({
    where: { id: membership.circleId },
    include: {
      members: {
        include: {
          user: {
            select: { id: true, name: true, profilePictureUrl: true },
          },
        },
        orderBy: { createdAt: "asc" },
      },
      places: {
        include: { notificationPrefs: true },
        orderBy: { createdAt: "asc" },
      },
      sosEvents: {
        where: { status: "active", AND: [sosVisibleTo(userId), sosNotLapsed()] },
        include: {
          member: { select: memberIdentitySelect },
          responses: { include: { member: { select: memberIdentitySelect } } },
        },
        orderBy: { createdAt: "desc" },
      },
    },
  });
  if (!circle) return null;

  // The asks that concern THIS member: aimed at everyone, aimed at them,
  // or sent by them (their own tracker). An ask aimed only at someone
  // else is not theirs to see or answer. Every ask from the last day is
  // returned, newest first, so that when Amy and Tom both ask, the hub
  // can name both and one check-in can be seen to answer both; the
  // newest also travels as latestCheckInRequest for older app builds.
  const checkInRequests = await prisma.familyCheckInRequest.findMany({
    where: {
      circleId: circle.id,
      createdAt: { gt: new Date(Date.now() - CHECK_IN_ASK_FRESH_MS) },
      OR: [
        { targetMemberIds: { isEmpty: true } },
        { targetMemberIds: { has: membership.id } },
        { requestedById: membership.id },
      ],
    },
    orderBy: { createdAt: "desc" },
    take: 20,
    include: {
      checkIns: { select: { memberId: true } },
      // Who asked, by name only - never their location (see requestCheckIn).
      requestedBy: {
        select: {
          id: true,
          nickname: true,
          user: { select: { id: true, name: true, profilePictureUrl: true } },
        },
      },
    },
  });
  const latestRequest = checkInRequests[0] ?? null;

  const hostTransition = await getHostTransitionState(circle.id);

  return {
    id: circle.id,
    name: circle.name,
    plan: circle.plan,
    themeColor: circle.themeColor,
    photoUrl: circle.photoUrl,
    hostTransitionActive: hostTransition.active,
    hostTransitionReason: hostTransition.reason,
    hostTransitionHostName: hostTransition.hostName,
    hostTransitionDaysLeft: hostTransition.daysLeft,
    hostTransitionLocked: hostTransition.locked,
    maxMembers: circle.maxMembers,
    anyoneCanRequestSnapshot: circle.anyoneCanRequestSnapshot,
    journeysSnapPointsOnly: circle.journeysSnapPointsOnly,
    myMemberId: membership.id,
    members: circle.members.map((m) =>
      serializeMember(m, { forSelf: m.userId === userId }),
    ),
    places: circle.places,
    activeSosEvents: circle.sosEvents.map(withLiveUntil),
    latestCheckInRequest: latestRequest,
    checkInRequests,
    createdAt: circle.createdAt,
  };
};

export const updateCircle = async (
  userId: string,
  input: {
    name?: string | undefined;
    themeColor?: string | null | undefined;
    anyoneCanRequestSnapshot?: boolean | undefined;
    journeysSnapPointsOnly?: boolean | undefined;
  },
  circleId?: string,
) => {
  const membership = await requireMembership(userId, circleId);
  if (membership.role !== "owner") {
    throw new HttpError(403, "Only the circle owner can edit the circle");
  }
  await assertHostAdminNotLocked(membership.circleId);
  const circle = await prisma.familyCircle.update({
    where: { id: membership.circleId },
    data: {
      ...(input.name !== undefined && { name: input.name }),
      ...(input.themeColor !== undefined && { themeColor: input.themeColor }),
      ...(input.anyoneCanRequestSnapshot !== undefined && {
        anyoneCanRequestSnapshot: input.anyoneCanRequestSnapshot,
      }),
      ...(input.journeysSnapPointsOnly !== undefined && {
        journeysSnapPointsOnly: input.journeysSnapPointsOnly,
      }),
    },
  });
  await notifyCircle({
    circleId: circle.id,
    socketEvent: SocketEvent.familyCircleUpdate,
    socketData: { circleId: circle.id },
  });
  // sosToWholeGroup is retired (product owner): the column stays, unused.
  const { sosToWholeGroup: _retired, ...rest } = circle;
  return rest;
};

export const deleteCircle = async (userId: string, circleId?: string) => {
  const membership = await requireMembership(userId, circleId);
  if (membership.role !== "owner") {
    throw new HttpError(403, "Only the circle owner can delete the circle");
  }
  const userIds = await getCircleUserIds(membership.circleId);
  const memberRows = await prisma.familyMember.findMany({
    where: { circleId: membership.circleId },
    select: { id: true },
  });
  await prisma.familyCircle.delete({ where: { id: membership.circleId } });

  pruneMembersFromSosLists(memberRows.map((m) => m.id)).catch((error) =>
    console.error("SOS list prune failed on circle delete:", error),
  );

  sendSocketEventToUsers({
    userIds,
    event: SocketEvent.familyCircleUpdate,
    data: { circleId: membership.circleId, deleted: true },
  });
};

/**
 * What leaving did, so the app can say the right thing: "left" (others
 * remain), "deleted" (the leaver was the last member, so the circle is
 * gone), "hostTransition" (the host left; the 7-day window started).
 */
export type LeaveCircleOutcome = "left" | "deleted" | "hostTransition";

/**
 * A member is about to leave (or be removed): their own running SOS ends
 * first (its audience is told, its trail wiped; the record stays in
 * "Past SOS"), and they come off the stored audience of every SOS still
 * running in this group, so no live point or "ended" notice reaches them.
 */
const detachFromCircleSos = async (member: {
  id: string;
  userId: string;
  circleId: string;
}) => {
  await endSosEventsOf(member.id, "resolved", member.id);
  const running = await prisma.familySosEvent.findMany({
    where: {
      circleId: member.circleId,
      status: "active",
      recipientUserIds: { has: member.userId },
    },
    select: { id: true, recipientUserIds: true },
  });
  for (const sos of running) {
    await prisma.familySosEvent.update({
      where: { id: sos.id },
      data: {
        recipientUserIds: sos.recipientUserIds.filter((id) => id !== member.userId),
      },
    });
  }
};

export const leaveCircle = async (
  userId: string,
  circleId?: string,
): Promise<{ outcome: LeaveCircleOutcome; circleId: string }> => {
  const membership = await requireMembership(userId, circleId);

  const otherMembers = await prisma.familyMember.count({
    where: { circleId: membership.circleId, id: { not: membership.id } },
  });
  if (otherMembers === 0) {
    // Last member out, host or not (a member can be the last one left after
    // the host walked out into a host transition): the circle goes with
    // them, so no memberless circle is left behind. The leaver's other
    // devices are told the same way deleteCircle tells everyone.
    await prisma.familyCircle.delete({ where: { id: membership.circleId } });
    pruneMembersFromSosLists([membership.id]).catch((error) =>
      console.error("SOS list prune failed on last-member leave:", error),
    );
    sendSocketEventToUsers({
      userIds: [userId],
      event: SocketEvent.familyCircleUpdate,
      data: { circleId: membership.circleId, deleted: true },
    });
    return { outcome: "deleted", circleId: membership.circleId };
  }

  if (membership.role === "owner") {

    // Leaving without naming a successor starts the 7-day host-transition
    // window instead of blocking: the circle and everyone already in it
    // keep SOS, check-ins and journeys, and an eligible member can take
    // over hosting at any point during (or after) that window.
    const user = await prisma.user.findUnique({
      where: { id: userId },
      select: { name: true },
    });
    const hostName = membership.nickname || user?.name || null;
    await detachFromCircleSos(membership);
    await prisma.familyMember.delete({ where: { id: membership.id } });
    await ensureHostTransitionStarted(membership.circleId, hostName);

    pruneMembersFromSosLists(
      [membership.id],
      membership.nickname ?? undefined,
    ).catch((error) => console.error("SOS list prune failed on leave:", error));

    // Leaving never announces, the host included: socket only, so the
    // member list (and the host-transition banner) refresh in the app.
    await notifyCircle({
      circleId: membership.circleId,
      socketEvent: SocketEvent.familyCircleUpdate,
      socketData: { circleId: membership.circleId },
    });
    return { outcome: "hostTransition", circleId: membership.circleId };
  }

  await detachFromCircleSos(membership);
  await prisma.familyMember.delete({ where: { id: membership.id } });

  // §28: the leaver comes off every SOS list, owners get told.
  pruneMembersFromSosLists(
    [membership.id],
    membership.nickname ?? undefined,
  ).catch((error) => console.error("SOS list prune failed on leave:", error));

  // Product spec: when someone leaves, the member list updates but NO
  // announcement push is sent. No title/body/type here, so notifyCircle
  // sends only the socket event that refreshes everyone's member list.
  await notifyCircle({
    circleId: membership.circleId,
    socketEvent: SocketEvent.familyCircleUpdate,
    socketData: { circleId: membership.circleId },
  });
  return { outcome: "left", circleId: membership.circleId };
};

// ---------------------------------------------------------------------------
// Ownership transfer (locked spec §29 TRANSFER)
// ---------------------------------------------------------------------------

/**
 * Why a member cannot host the circle, or `null` when they can.
 *
 * V1: hosting is an administrative role, not a paid one. Paying for a
 * sponsored group stays with the purchase's payer whoever hosts (payer
 * departure and reassignment are open decision R02), and an individually
 * funded group needs no one to pay for the group as a whole. So the only
 * bar left is the role: children and legacy guests don't host.
 */
const transferIneligibilityReason = async (
  _candidateUserId: string,
  candidateRole?: FamilyRole,
): Promise<string | null> => {
  if (candidateRole === "guest") return "Guests can't host";
  if (candidateRole === "child") return "Children can't host";
  return null;
};

/**
 * Members the owner could hand the circle to, each with eligibility.
 * Ineligible members are returned greyed with a reason, never hidden (§29).
 */
export const listTransferCandidates = async (
  userId: string,
  circleId?: string,
) => {
  const membership = await requireMembership(userId, circleId);
  if (membership.role !== "owner") {
    throw new HttpError(403, "Only the circle owner can transfer ownership");
  }

  const members = await prisma.familyMember.findMany({
    where: { circleId: membership.circleId },
    include: {
      user: { select: { id: true, name: true, profilePictureUrl: true } },
    },
    orderBy: { createdAt: "asc" },
  });
  const memberCount = members.length;

  const candidates = [];
  for (const member of members) {
    if (member.id === membership.id) continue;
    const reason = await transferIneligibilityReason(member.userId, member.role);
    candidates.push({
      memberId: member.id,
      name: member.nickname || member.user.name || "Family member",
      profilePictureUrl: member.photoUrl || member.user.profilePictureUrl,
      role: member.role,
      eligible: reason === null,
      reason,
    });
  }
  return { circleId: membership.circleId, memberCount, candidates };
};

/**
 * §29 TRANSFER: seats move to the new host, features continue
 * uninterrupted, and the prior host stays on as an adult member (they may
 * leave immediately after if they wish).
 */
export const transferOwnership = async (
  userId: string,
  newOwnerMemberId: string,
  circleId?: string,
) => {
  const membership = await requireMembership(userId, circleId);
  if (membership.role !== "owner") {
    throw new HttpError(403, "Only the circle owner can transfer ownership");
  }
  if (newOwnerMemberId === membership.id) {
    throw new HttpError(400, "You already own this circle");
  }

  const newOwnerMember = await prisma.familyMember.findFirst({
    where: { id: newOwnerMemberId, circleId: membership.circleId },
    include: { user: { select: { id: true, name: true } } },
  });
  if (!newOwnerMember) {
    throw new HttpError(404, "Member not found in this circle");
  }

  const reason = await transferIneligibilityReason(
    newOwnerMember.userId,
    newOwnerMember.role,
  );
  if (reason) {
    throw new HttpError(
      400,
      `This member can't take over the circle: ${reason}`,
    );
  }

  const [circle] = await prisma.$transaction([
    prisma.familyCircle.update({
      where: { id: membership.circleId },
      data: {
        createdById: newOwnerMember.userId,
        hostTransitionStartedAt: null,
        hostTransitionHostName: null,
      },
    }),
    prisma.familyMember.update({
      where: { id: newOwnerMember.id },
      data: { role: "owner" },
    }),
    prisma.familyMember.update({
      where: { id: membership.id },
      data: { role: "adult" },
    }),
  ]);

  const newOwnerName =
    newOwnerMember.nickname || newOwnerMember.user.name || "a member";
  await notifyCircle({
    circleId: circle.id,
    title: circle.name,
    body: `${newOwnerName} is now hosting this circle`,
    type: PushNotificationType.familyCircleUpdate,
    socketEvent: SocketEvent.familyCircleUpdate,
    socketData: { circleId: circle.id },
  });
  return circle;
};

/**
 * Takeover: when a circle is in a host transition — its host's ALRT+
 * lapsed, or the host left/deleted their account — an eligible member can
 * take over hosting without the previous host acting. The bar is the same
 * as a §29 transfer — active subscription, a free circle slot, and enough
 * free seats to absorb every membership. If the previous host is still a
 * member (the entitlement-lapsed case), they stay on as an ordinary
 * member; if they already left or were deleted, there is nobody to demote.
 *
 * Only a circle in transition can be taken over; a live circle changes
 * hands through the host-initiated transfer, never out from under an
 * active host.
 */
export const takeOverCircle = async (userId: string, circleId?: string) => {
  const membership = await requireMembership(userId, circleId);
  if (membership.role === "owner") {
    throw new HttpError(400, "You already host this circle");
  }
  if (membership.role === "guest") {
    throw new HttpError(403, "Guests can't host");
  }

  const transition = await getHostTransitionState(membership.circleId);
  if (!transition.active) {
    throw new HttpError(
      400,
      "This circle isn't in a host transition. Ask the host to hand it over instead",
    );
  }

  const host = await prisma.familyMember.findFirst({
    where: { circleId: membership.circleId, role: "owner" },
  });

  const reason = await transferIneligibilityReason(userId, membership.role);
  if (reason) {
    throw new HttpError(400, `You can't take over this circle: ${reason}`);
  }

  const circleUpdate = prisma.familyCircle.update({
    where: { id: membership.circleId },
    data: {
      createdById: userId,
      hostTransitionStartedAt: null,
      hostTransitionHostName: null,
    },
  });
  const newOwnerUpdate = prisma.familyMember.update({
    where: { id: membership.id },
    data: { role: "owner" },
  });

  const [circle] = host
    ? await prisma.$transaction([
        circleUpdate,
        newOwnerUpdate,
        prisma.familyMember.update({
          where: { id: host.id },
          data: { role: "adult" },
        }),
      ])
    : await prisma.$transaction([circleUpdate, newOwnerUpdate]);

  const newHostName =
    membership.nickname ||
    (await prisma.user.findUnique({
      where: { id: userId },
      select: { name: true },
    }))?.name ||
    "a member";
  await notifyCircle({
    circleId: circle.id,
    title: circle.name,
    body: `${newHostName} is now hosting this circle`,
    type: PushNotificationType.familyCircleUpdate,
    socketEvent: SocketEvent.familyCircleUpdate,
    socketData: { circleId: circle.id },
  });
  return circle;
};

/**
 * Everyone the caller could put on an SOS list: each circle they belong to,
 * with its members. Names are the ones those circles already show their
 * members — nothing crosses a circle boundary that wasn't visible inside it.
 */
export const listSosRecipients = async (userId: string) => {
  const memberships = await prisma.familyMember.findMany({
    where: { userId },
    orderBy: { createdAt: "asc" },
    include: {
      circle: {
        include: {
          members: {
            include: {
              user: {
                select: { id: true, name: true, profilePictureUrl: true },
              },
            },
            orderBy: { createdAt: "asc" },
          },
        },
      },
    },
  });

  return memberships.map((membership) => ({
    circleId: membership.circleId,
    name: membership.circle.name,
    themeColor: membership.circle.themeColor,
    photoUrl: membership.circle.photoUrl,
    members: membership.circle.members
      .filter((member) => member.userId !== userId)
      .map((member) => ({
        memberId: member.id,
        name: member.nickname || member.user.name || "Family member",
        profilePictureUrl: member.photoUrl || member.user.profilePictureUrl,
        role: member.role,
      })),
  }));
};

export const removeMember = async (userId: string, memberId: string) => {
  // Anchor on the target so the right circle's ownership is checked even
  // when the caller belongs to several circles.
  const target = await prisma.familyMember.findUnique({
    where: { id: memberId },
    include: { user: { select: { name: true } } },
  });
  if (!target) {
    throw new HttpError(404, "Member not found in your circle");
  }

  const membership = await requireMembership(userId, target.circleId);
  if (membership.role !== "owner") {
    throw new HttpError(403, "Only the circle owner can remove members");
  }
  if (membership.id === memberId) {
    throw new HttpError(400, "Use leave/delete instead of removing yourself");
  }

  await detachFromCircleSos(target);
  await prisma.familyMember.delete({ where: { id: target.id } });

  // §28: departed members leave every SOS list, owners get told.
  pruneMembersFromSosLists([target.id], target.nickname ?? undefined).catch(
    (error) => console.error("SOS list prune failed on remove:", error),
  );

  sendSocketEventToUsers({
    userIds: [target.userId],
    event: SocketEvent.familyCircleUpdate,
    data: { circleId: membership.circleId, removed: true },
  });
  const removedName = target.nickname || target.user.name || "A family member";
  await notifyCircle({
    circleId: membership.circleId,
    title: "Family circle update",
    body: `${removedName} was removed from your family circle`,
    type: PushNotificationType.familyCircleUpdate,
    socketEvent: SocketEvent.familyCircleUpdate,
    socketData: { circleId: membership.circleId },
  });
};

export const updateOwnMember = async (
  userId: string,
  input: {
    nickname?: string | undefined;
    sharingLevel?: FamilySharingLevel | undefined;
    colorHex?: string | null | undefined;
  },
  circleId?: string,
) => {
  const membership = await requireMembership(userId, circleId);

  const data: Record<string, unknown> = {};
  if (input.nickname !== undefined) data.nickname = input.nickname;
  if (input.colorHex !== undefined) data.colorHex = input.colorHex;
  if (input.sharingLevel !== undefined) {
    data.sharingLevel = input.sharingLevel;
    // Turning sharing off clears the stored live location immediately.
    if (input.sharingLevel === "off") {
      data.latitude = null;
      data.longitude = null;
      data.locationLabel = null;
      data.locationUpdatedAt = null;
      data.batteryLevel = null;
      data.isMoving = false;
      data.currentPlaceId = null;
    }
  }

  const updated = await prisma.familyMember.update({
    where: { id: membership.id },
    data,
  });

  // A narrower setting applies to a running SOS at once (provisional, R12).
  if (input.sharingLevel !== undefined && input.sharingLevel !== "precise") {
    await narrowRunningSosFor(membership.id, input.sharingLevel);
  }

  await notifyCircle({
    circleId: membership.circleId,
    socketEvent: SocketEvent.familyCircleUpdate,
    socketData: { circleId: membership.circleId },
  });

  return updated;
};

/**
 * Stores an uploaded group picture for the circle itself.
 *
 * Owner-only, like every other circle setting: the picture is how the whole
 * group is recognised on the hub, the switcher and the home-screen widget,
 * so one person sets it rather than the last member to upload winning.
 */
export const updateCirclePhoto = async (
  userId: string,
  photoUrl: string,
  circleId?: string,
) => {
  const membership = await requireMembership(userId, circleId);
  if (membership.role !== "owner") {
    throw new HttpError(403, "Only the circle owner can change the group picture");
  }

  const previous = membership.circle.photoUrl;
  const circle = await prisma.familyCircle.update({
    where: { id: membership.circleId },
    data: { photoUrl },
  });

  await notifyCircle({
    circleId: circle.id,
    socketEvent: SocketEvent.familyCircleUpdate,
    socketData: { circleId: circle.id },
  });

  return { circle, previousPhotoUrl: previous };
};

/**
 * Clears the group picture, dropping the circle back to its initial and
 * theme colour. Returns the old URL so the caller can delete the object.
 */
export const removeCirclePhoto = async (userId: string, circleId?: string) => {
  const membership = await requireMembership(userId, circleId);
  if (membership.role !== "owner") {
    throw new HttpError(403, "Only the circle owner can change the group picture");
  }

  const previous = membership.circle.photoUrl;
  const circle = await prisma.familyCircle.update({
    where: { id: membership.circleId },
    data: { photoUrl: null },
  });

  await notifyCircle({
    circleId: circle.id,
    socketEvent: SocketEvent.familyCircleUpdate,
    socketData: { circleId: circle.id },
  });

  return { circle, previousPhotoUrl: previous };
};

/** Stores an uploaded circle photo for the calling member. */
export const updateOwnMemberPhoto = async (
  userId: string,
  photoUrl: string,
  circleId?: string,
) => {
  const membership = await requireMembership(userId, circleId);
  const previous = membership.photoUrl;

  const updated = await prisma.familyMember.update({
    where: { id: membership.id },
    data: { photoUrl },
  });

  await notifyCircle({
    circleId: membership.circleId,
    socketEvent: SocketEvent.familyCircleUpdate,
    socketData: { circleId: membership.circleId },
  });

  return { updated, previousPhotoUrl: previous };
};

// ---------------------------------------------------------------------------
// Invites
// ---------------------------------------------------------------------------

const generateInviteCode = (): string => {
  let code = "";
  const bytes = crypto.randomBytes(5);
  for (const b of bytes) {
    code += INVITE_CODE_ALPHABET[b % INVITE_CODE_ALPHABET.length];
  }
  return `ALRT-${code}`;
};

export const createInvite = async (
  userId: string,
  circleId?: string,
  isGuestInvite = false,
) => {
  const membership = await requireMembership(userId, circleId);
  if (membership.role === "child") {
    throw new HttpError(403, "Children cannot create invites");
  }
  if (membership.role === "guest") {
    throw new HttpError(403, "Guests cannot create invites");
  }
  // V1 retires consumer guests: no new guest invites.
  if (isGuestInvite) {
    throw new HttpError(
      400,
      "Guest invites are no longer available. Invite them as a member instead.",
    );
  }
  // Only the host invites. In a sponsored group each joiner uses part of
  // the plan's capacity, which is checked again when they join.
  if (membership.role !== "owner") {
    throw new HttpError(
      403,
      "Only the group owner can invite people to this group",
    );
  }
  await assertHostAdminNotLocked(membership.circleId);

  // Retry on the (unlikely) unique-code collision.
  for (let attempt = 0; attempt < 5; attempt++) {
    try {
      return await prisma.familyInvite.create({
        data: {
          circleId: membership.circleId,
          code: generateInviteCode(),
          createdById: membership.id,
          isGuestInvite,
          // One code can fill the group: the cap, not a smaller default.
          maxUses: DEFAULT_MAX_MEMBERS,
          expiresAt: new Date(Date.now() + 7 * 24 * 60 * 60 * 1000), // 7 days
        },
      });
    } catch (error: any) {
      if (error?.code !== "P2002") throw error;
    }
  }
  throw new HttpError(500, "Could not generate an invite code. Try again.");
};

export const listInvites = async (userId: string, circleId?: string) => {
  const membership = await requireMembership(userId, circleId);
  return prisma.familyInvite.findMany({
    where: {
      circleId: membership.circleId,
      isRevoked: false,
      OR: [{ expiresAt: null }, { expiresAt: { gt: new Date() } }],
    },
    orderBy: { createdAt: "desc" },
  });
};

export const revokeInvite = async (userId: string, inviteId: string) => {
  const invite = await prisma.familyInvite.findUnique({
    where: { id: inviteId },
  });
  if (!invite) throw new HttpError(404, "Invite not found");

  const membership = await requireMembership(userId, invite.circleId);
  if (membership.role === "child") {
    throw new HttpError(403, "Children cannot revoke invites");
  }
  // Only the host, or whoever made the code, can revoke it.
  if (membership.role !== "owner" && invite.createdById !== membership.id) {
    throw new HttpError(
      403,
      "Only the group owner can revoke this invite",
      "HOST_ONLY",
    );
  }
  return prisma.familyInvite.update({
    where: { id: invite.id },
    data: { isRevoked: true },
  });
};

export const joinCircleWithCode = async (userId: string, code: string) => {
  const invite = await prisma.familyInvite.findUnique({
    where: { code: code.trim().toUpperCase() },
    include: { circle: { include: { members: true } } },
  });

  // One reason per failure, so the joiner (and the scanner UI) can say
  // exactly what went wrong instead of one blanket "invalid or expired".
  // All 404: none of these codes can be joined, and the distinction is
  // useful to the person holding the code, not to an attacker guessing
  // codes (the alphabet gives ~10^9 codes and joins are rate-limited).
  if (!invite) {
    throw new HttpError(
      404,
      "That code doesn't match any family circle. Check it and try again.",
    );
  }
  if (invite.isRevoked) {
    throw new HttpError(
      404,
      "This invite code was revoked by the host. Ask them for a new one.",
    );
  }
  if (invite.expiresAt && invite.expiresAt < new Date()) {
    throw new HttpError(
      404,
      "This invite code has expired. Ask the host for a new one.",
    );
  }
  if (invite.useCount >= invite.maxUses) {
    throw new HttpError(
      404,
      "This invite code has already been used the maximum number of times. Ask the host for a new one.",
    );
  }

  // V1 retires consumer guests: an old guest code is not redeemed as a
  // full member (that would widen what it grants) nor as a guest.
  if (invite.isGuestInvite) {
    throw new HttpError(
      404,
      "This guest invite is no longer valid. Ask the host for a new invite.",
    );
  }

  if (invite.circle.members.some((m) => m.userId === userId)) {
    throw new HttpError(400, "You are already a member of this circle");
  }

  // Joining is free for the joiner. Everything that depends on the current
  // headcount runs inside one transaction holding the circle row lock, so
  // two simultaneous joins (or a replayed invite) can't both take the last
  // place. The (circleId, userId) unique index stops duplicate rows.
  const member = await prisma.$transaction(async (tx) => {
    await tx.$queryRaw`SELECT id FROM "FamilyCircle" WHERE id = ${invite.circleId} FOR UPDATE`;
    const fresh = await tx.familyInvite.findUnique({ where: { id: invite.id } });
    if (!fresh || fresh.isRevoked || fresh.useCount >= fresh.maxUses) {
      throw new HttpError(404, "This invite code can no longer be used. Ask the host for a new one.");
    }
    // Sponsored groups: every person counts against the plan's 6/20/50,
    // which replaces the record's own size limit (a Group 50 must reach
    // 50). Individually funded groups are capped at 20, strictly: the cap
    // never goes above 20 whatever the row's own maxMembers says, and older
    // rows still holding the retired default of 10 get the same 20 (their
    // stored value predates the 20 rule and is not a host choice).
    const coverage = await assertSponsoredCapacity(invite.circleId, 1, tx);
    const sponsoredCapacity =
      coverage.fundingMode === "sponsored" ? coverage.capacity : null;
    if (sponsoredCapacity === null) {
      const people = await tx.familyMember.count({ where: { circleId: invite.circleId } });
      const cap = DEFAULT_MAX_MEMBERS;
      if (people >= cap) {
        throw new HttpError(400, "This group is full", "GROUP_FULL", {
          capacity: cap,
          sponsored: false,
        });
      }
    }
    const already = await tx.familyMember.findFirst({
      where: { circleId: invite.circleId, userId },
      select: { id: true },
    });
    if (already) throw new HttpError(400, "You are already a member of this circle");
    const created = await tx.familyMember.create({
      data: { circleId: invite.circleId, userId, role: "adult" },
      include: {
        user: { select: { id: true, name: true, profilePictureUrl: true } },
      },
    });
    await tx.familyInvite.update({
      where: { id: invite.id },
      data: { useCount: { increment: 1 } },
    });
    return created;
  });

  await notifyCircle({
    circleId: invite.circleId,
    excludeMemberIds: [member!.id],
    title: invite.circle.name,
    body: `${member!.user.name || "A new member"} joined your family circle`,
    data: { circleId: invite.circleId },
    type: PushNotificationType.familyCircleUpdate,
    socketEvent: SocketEvent.familyCircleUpdate,
    socketData: { circleId: invite.circleId },
  });

  // Points & Badge Logic v1.1: joining a family group earns 10, once.
  await awardFamilyJoined(userId, invite.circleId);

  return member!;
};

// ---------------------------------------------------------------------------
// Check-ins
// ---------------------------------------------------------------------------

export const createCheckIn = async (
  userId: string,
  input: {
    status?: FamilyCheckInStatus | undefined;
    message?: string | undefined;
    latitude?: number | undefined;
    longitude?: number | undefined;
    requestId?: string | undefined;
    hazardId?: string | undefined;
  },
  circleId?: string,
) => {
  const membership = await requireMembership(userId, circleId);
  await assertConnectionAccess(userId, membership.circleId);
  // "safe" is the stored value of an ordinary check-in (enum kept for
  // existing rows); it is never shown or pushed as a claim of safety.
  const status: FamilyCheckInStatus = input.status ?? "safe";

  // An alert link is only stored when it names a real, published alert
  // (the id has no foreign key). Anything else is refused rather than
  // written verbatim, so what the circle later sees as "near <alert>" is
  // always an alert that exists.
  if (input.hazardId) {
    const hazard = await prisma.hazard.findFirst({
      where: { id: input.hazardId, reviewStatus: "accepted" },
      select: { id: true },
    });
    if (!hazard) throw new HttpError(400, "That alert does not exist");
  }

  // The member's saved sharing level is a ceiling (Option A, approved):
  // a check-in carries precise coordinates only for "precise" members.
  // "approximate" members surface a suburb label through the member
  // snapshot instead (see checkInController); "alertsOnly" and "off"
  // never put coordinates on a check-in, whatever the client sent.
  const coordinates =
    input.latitude !== undefined &&
    input.longitude !== undefined &&
    membership.sharingLevel === "precise"
      ? { latitude: input.latitude, longitude: input.longitude }
      : {};

  const checkIn = await prisma.$transaction(async (tx) => {
    const created = await tx.familyCheckIn.create({
      data: {
        circleId: membership.circleId,
        memberId: membership.id,
        status,
        ...(input.message && { message: input.message }),
        ...coordinates,
        ...(input.requestId && { requestId: input.requestId }),
        ...(input.hazardId && { hazardId: input.hazardId }),
      },
      include: { member: { select: memberIdentitySelect } },
    });
    await tx.familyMember.update({
      where: { id: membership.id },
      data: { lastCheckInAt: created.createdAt },
    });
    return created;
  });

  // No XP for checking in: safety actions never earn points. (The streak
  // touch that used to live here was removed with the streak multiplier.)

  const memberName =
    checkIn.member.nickname || checkIn.member.user.name || "A family member";
  const isHelp = status === "needsHelp";

  // A check-in is factual: it says the person checked in, never that they
  // are safe (master spec §11).
  await notifyCircle({
    circleId: membership.circleId,
    excludeMemberIds: [membership.id],
    title: isHelp ? `${memberName} needs help` : `${memberName} checked in`,
    // The member's own message stays inside the app: a lock-screen
    // preview is not the place for free text about someone's situation.
    body: isHelp ? "Reach out now. Open ALRT for details." : "Open ALRT to see their check-in.",
    data: { circleId: membership.circleId, checkInId: checkIn.id },
    type: PushNotificationType.familyCheckIn,
    urgent: isHelp,
    socketEvent: SocketEvent.familyCheckIn,
    socketData: checkIn,
  });

  return checkIn;
};

export const requestCheckIn = async (
  userId: string,
  input: {
    message?: string | undefined;
    hazardId?: string | undefined;
    memberIds?: string[] | undefined;
  },
  circleId?: string,
) => {
  const membership = await requireMembership(userId, circleId);
  // "Check on" is a covered connection feature (V1 access model).
  await assertConnectionAccess(userId, membership.circleId);

  // Targets: only real members of THIS circle, never the requester
  // (nobody is waiting on themself), de-duplicated. An ask that names
  // nobody valid is a mistake, not a broadcast - refuse it rather than
  // quietly asking everyone.
  const requestedIds = Array.from(new Set(input.memberIds ?? [])).filter(
    (id) => id !== membership.id,
  );
  let targetMemberIds: string[] = [];
  if (input.memberIds && input.memberIds.length > 0) {
    const targets = await prisma.familyMember.findMany({
      where: { circleId: membership.circleId, id: { in: requestedIds } },
      select: { id: true },
    });
    targetMemberIds = targets.map((t) => t.id);
    if (targetMemberIds.length === 0) {
      throw new HttpError(400, "None of those people are in this circle");
    }
    if (targetMemberIds.length !== requestedIds.length) {
      throw new HttpError(400, "Some of those people are not in this circle");
    }
  }

  const request = await prisma.familyCheckInRequest.create({
    data: {
      circleId: membership.circleId,
      requestedById: membership.id,
      targetMemberIds,
      ...(input.message && { message: input.message }),
      ...(input.hazardId && { hazardId: input.hazardId }),
    },
    include: {
      // Only who asked, never where they are: this broadcasts to every
      // other circle member, and a check-in request never carries the
      // requester's location (see backend/CLAUDE.md — location leaves a
      // phone only by the owner's action).
      requestedBy: {
        select: {
          id: true,
          nickname: true,
          user: { select: { id: true, name: true, profilePictureUrl: true } },
        },
      },
    },
  });

  const requesterName =
    request.requestedBy.nickname ||
    request.requestedBy.user.name ||
    "A family member";

  const isTargeted = targetMemberIds.length > 0;
  await notifyCircle({
    circleId: membership.circleId,
    excludeMemberIds: [membership.id],
    // A targeted ask reaches its targets only: nobody else is asked, so
    // nobody else is told.
    ...(isTargeted ? { onlyMemberIds: targetMemberIds } : {}),
    title: "Check-in requested",
    body:
      input.message ||
      (isTargeted
        ? `${requesterName} asked you to check in.`
        : `${requesterName} asked everyone to check in.`),
    data: { circleId: membership.circleId, requestId: request.id },
    type: PushNotificationType.familyCheckInRequest,
    socketEvent: SocketEvent.familyCheckInRequest,
    socketData: request,
  });

  return request;
};

/**
 * Cancels an outstanding "ask everyone to check in" request. Only the
 * member who asked, or the circle owner, may cancel it. Deleting the row
 * is enough on its own: FamilyCheckIn.requestId is onDelete: SetNull, so
 * any check-in that already answered this request keeps its own record,
 * it just stops being attributed to a now-cancelled ask.
 */
export const cancelCheckInRequest = async (
  userId: string,
  requestId: string,
) => {
  const request = await prisma.familyCheckInRequest.findUnique({
    where: { id: requestId },
  });
  if (!request) {
    throw new HttpError(404, "Check-in request not found");
  }
  const membership = await requireMembership(userId, request.circleId);
  if (request.requestedById !== membership.id && membership.role !== "owner") {
    throw new HttpError(
      403,
      "Only the person who asked, or the circle owner, can cancel this request",
    );
  }
  await prisma.familyCheckInRequest.delete({ where: { id: requestId } });

  await notifyCircle({
    circleId: request.circleId,
    socketEvent: SocketEvent.familyCircleUpdate,
    socketData: { circleId: request.circleId },
  });

  return { cancelled: true };
};

export const listRecentCheckIns = async (
  userId: string,
  limit = 30,
  circleId?: string,
) => {
  const membership = await requireMembership(userId, circleId);
  const rows = await prisma.familyCheckIn.findMany({
    where: { circleId: membership.circleId },
    orderBy: { createdAt: "desc" },
    take: Math.min(limit, 100),
    include: { member: { select: memberIdentitySelect } },
  });
  // Read-time TTL: a check-in's coordinates are a one-hour snapshot, the
  // same promise the member snapshot makes. Enforced here so it never
  // depends on the purge sweep (which only runs where scheduled jobs are on).
  const hourAgo = new Date(Date.now() - CHECK_IN_LOCATION_TTL_MS);
  const stripped = rows.map((row) =>
    row.createdAt < hourAgo && (row.latitude != null || row.longitude != null)
      ? { ...row, latitude: null, longitude: null }
      : row,
  );
  return withHazardTitles(stripped);
};

/**
 * "Send to my group" from the alert detail screen. Pushes a public alert
 * (by id) to every OTHER member of one of the sender's groups, with an
 * optional short note. Recipients are chosen exactly as a check-in's are
 * (every member of the circle minus the sender; sendPushNotificationToUser
 * then applies the per-user device-token and deletion rules).
 *
 * Nothing is written to the database: this is a referral to an alert that
 * already exists, not a check-in, and never carries a location.
 */
export const shareHazardWithCircle = async (
  userId: string,
  hazardId: string,
  input: { circleId: string; message?: string | undefined },
) => {
  // Sharing an alert into a group you are not in is a refusal, not a
  // "no circle yet" lookup miss, so the helper's 404 becomes a 403 here.
  let membership: Awaited<ReturnType<typeof requireMembership>>;
  try {
    membership = await requireMembership(userId, input.circleId);
  } catch (error) {
    if (error instanceof HttpError && error.statusCode === 404) {
      throw new HttpError(403, "You are not a member of this circle");
    }
    throw error;
  }

  await assertConnectionAccess(userId, membership.circleId);

  // Visible alerts only: an accepted hazard, or one from an official
  // source (sourceId set; ingestion writes those as accepted anyway). A
  // pending or rejected community report cannot be pushed to a group.
  const hazard = await prisma.hazard.findFirst({
    where: {
      id: hazardId,
      OR: [{ reviewStatus: "accepted" }, { sourceId: { not: null } }],
    },
    select: { id: true, title: true },
  });
  if (!hazard) throw new HttpError(404, "That alert does not exist");

  const sender = await prisma.familyMember.findUnique({
    where: { id: membership.id },
    select: memberIdentitySelect,
  });
  const senderName =
    sender?.nickname || sender?.user.name || membership.nickname || "A family member";

  const note = input.message?.trim();
  const recipientUserIds = await getCircleUserIds(membership.circleId, [
    membership.id,
  ]);

  const payload = {
    notificationType: PushNotificationType.familyHazardShare,
    hazardId: hazard.id,
    circleId: membership.circleId,
  };

  await notifyUsers({
    userIds: recipientUserIds,
    title: `${senderName} sent you an alert`,
    body: note ? `${hazard.title}\n${note}` : hazard.title,
    data: payload,
    type: PushNotificationType.familyHazardShare,
    socketEvent: SocketEvent.familyHazardShare,
    socketData: {
      ...payload,
      hazardTitle: hazard.title,
      senderMemberId: membership.id,
      senderName,
      ...(note && { message: note }),
    },
  });

  return { sent: recipientUserIds.length };
};

/**
 * The alert a check-in was made from, by title, so the circle can read
 * "near <alert>" and open it. Looked up here because the link is an id
 * without a foreign key; an alert since removed simply has no title.
 */
const withHazardTitles = async <T extends { hazardId: string | null }>(
  rows: T[],
): Promise<(T & { hazard: { id: string; title: string } | null })[]> => {
  const ids = [...new Set(rows.map((r) => r.hazardId).filter((id): id is string => !!id))];
  const hazards = ids.length
    ? await prisma.hazard.findMany({
        where: { id: { in: ids } },
        select: { id: true, title: true },
      })
    : [];
  const byId = new Map(hazards.map((h) => [h.id, h]));
  return rows.map((row) => ({
    ...row,
    hazard: row.hazardId ? (byId.get(row.hazardId) ?? null) : null,
  }));
};

// ---------------------------------------------------------------------------
// Scheduled check-ins: a member's Daily reminder to check in (never a check-in).
// timeOfDay is in the member's local timezone (IANA, e.g. "Australia/Brisbane").
// ---------------------------------------------------------------------------

const MAX_SCHEDULED_CHECK_INS_PER_MEMBER = 3;

/**
 * Returns the current "HH:mm" and the start-of-day (UTC) for a given IANA
 * timezone. Uses Intl to handle DST transitions correctly.
 */
const clockForZone = (
  now: Date,
  tz: string,
): { hhmm: string; dayStartUtc: Date } => {
  const fmt = new Intl.DateTimeFormat("en-GB", {
    timeZone: tz,
    hour: "2-digit",
    minute: "2-digit",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour12: false,
  });
  const parts = Object.fromEntries(
    fmt.formatToParts(now).map((p) => [p.type, p.value]),
  );
  const hhmm = `${parts.hour}:${parts.minute}`;

  // Build the local midnight as a UTC instant.
  // Parse the local date, then find UTC offset by comparing the local
  // representation back to the real time.
  const localMidnightStr = `${parts.year}-${parts.month}-${parts.day}T00:00:00`;
  // Compute offset: diff between now-UTC and the formatted local time.
  const localNowMs =
    new Date(
      `${parts.year}-${parts.month}-${parts.day}T${parts.hour}:${parts.minute}:00Z`,
    ).getTime();
  const offsetMs = localNowMs - now.getTime();
  // dayStartUtc = local midnight as a UTC instant
  const dayStartUtc = new Date(
    new Date(localMidnightStr + "Z").getTime() - offsetMs,
  );

  return { hhmm, dayStartUtc };
};

const scheduledCheckInInclude = {
  member: { select: memberIdentitySelect },
} as const;

const isUsableTimeZone = (tz: string): boolean => {
  try {
    Intl.DateTimeFormat(undefined, { timeZone: tz });
    return true;
  } catch {
    return false;
  }
};

/**
 * Whole-hour Etc zone for a UTC offset in minutes. Etc zones carry the
 * inverted POSIX sign: UTC+8 is "Etc/GMT-8", UTC-5 is "Etc/GMT+5".
 */
const etcZoneForHours = (hours: number): string => {
  if (hours === 0) return "Etc/GMT";
  return `Etc/GMT${hours < 0 ? "+" : "-"}${Math.abs(hours)}`;
};

/**
 * Resolves a phone's UTC offset (minutes east of UTC) to a time zone the
 * scheduler can evaluate with Intl. Whole hours map to an Etc zone; other
 * offsets (e.g. +09:30, +05:45) use a fixed-offset zone string when the
 * runtime accepts one, otherwise the nearest whole-hour Etc zone.
 * Returns undefined when the offset is not usable.
 */
export const zoneFromOffset = (
  utcOffsetMinutes: number | undefined,
): string | undefined => {
  if (
    utcOffsetMinutes === undefined ||
    !Number.isInteger(utcOffsetMinutes) ||
    Math.abs(utcOffsetMinutes) > 840
  ) {
    return undefined;
  }
  if (utcOffsetMinutes % 60 === 0) {
    return etcZoneForHours(utcOffsetMinutes / 60);
  }
  const abs = Math.abs(utcOffsetMinutes);
  const hh = String(Math.floor(abs / 60)).padStart(2, "0");
  const mm = String(abs % 60).padStart(2, "0");
  const fixed = `${utcOffsetMinutes < 0 ? "-" : "+"}${hh}:${mm}`;
  if (isUsableTimeZone(fixed)) return fixed;
  return etcZoneForHours(Math.round(utcOffsetMinutes / 60));
};

export const createScheduledCheckIn = async (
  userId: string,
  input: {
    timeOfDay: string;
    timezone?: string | undefined;
    utcOffsetMinutes?: number | undefined;
    mode?: FamilyScheduledCheckInMode | undefined;
  },
  circleId?: string,
) => {
  const membership = await requireMembership(userId, circleId);
  // Same access as a check-in (V1 access model): without it the reminder
  // would be saved and then silently skipped every day, so say so now.
  await assertConnectionAccess(userId, membership.circleId);

  // A scheduled check-in is a local time and the server never guesses the
  // zone (no Brisbane default): the client sends an IANA zone or, failing
  // that, the phone's UTC offset.
  const tz = input.timezone?.trim() || zoneFromOffset(input.utcOffsetMinutes);
  if (!tz) {
    throw new HttpError(
      400,
      "timezone is required for a scheduled check-in (an IANA zone such as Australia/Perth)",
    );
  }
  if (!isUsableTimeZone(tz)) {
    throw new HttpError(400, `Invalid timezone: ${tz}`);
  }

  const count = await prisma.familyScheduledCheckIn.count({
    where: { memberId: membership.id },
  });
  if (count >= MAX_SCHEDULED_CHECK_INS_PER_MEMBER) {
    throw new HttpError(
      400,
      `You can have at most ${MAX_SCHEDULED_CHECK_INS_PER_MEMBER} scheduled check-ins`,
    );
  }

  return prisma.familyScheduledCheckIn.upsert({
    where: {
      memberId_timeOfDay: {
        memberId: membership.id,
        timeOfDay: input.timeOfDay,
      },
    },
    create: {
      circleId: membership.circleId,
      memberId: membership.id,
      timeOfDay: input.timeOfDay,
      timezone: tz,
      mode: input.mode ?? "prompted",
    },
    update: { mode: input.mode ?? "prompted", timezone: tz },
    include: scheduledCheckInInclude,
  });
};

export const listScheduledCheckIns = async (
  userId: string,
  circleId?: string,
) => {
  const membership = await requireMembership(userId, circleId);
  return prisma.familyScheduledCheckIn.findMany({
    where: { circleId: membership.circleId },
    orderBy: { timeOfDay: "asc" },
    include: scheduledCheckInInclude,
  });
};

export const deleteScheduledCheckIn = async (
  userId: string,
  scheduledCheckInId: string,
) => {
  const schedule = await prisma.familyScheduledCheckIn.findUnique({
    where: { id: scheduledCheckInId },
  });
  if (!schedule) {
    throw new HttpError(404, "Scheduled check-in not found");
  }
  const membership = await requireMembership(userId, schedule.circleId);
  if (schedule.memberId !== membership.id && membership.role !== "owner") {
    throw new HttpError(
      403,
      "Only the member or the circle owner can remove this schedule",
    );
  }
  await prisma.familyScheduledCheckIn.delete({
    where: { id: scheduledCheckInId },
  });
  return { deleted: true };
};

/**
 * Fires every schedule whose timeOfDay matches the current local-time minute
 * (in the schedule's own timezone) and hasn't fired yet today.
 * Called by the scheduler once a minute.
 *
 * Groups schedules by timezone so each zone is evaluated against its own clock.
 */
export const fireDueScheduledCheckIns = async () => {
  const now = new Date();

  // Collect all distinct timezones that have scheduled check-ins.
  const zones: { timezone: string }[] = await prisma.$queryRaw`
    SELECT DISTINCT "timezone" FROM "FamilyScheduledCheckIn"
  `;

  // For each timezone, find schedules whose timeOfDay matches the local HH:mm
  // and haven't fired since local midnight.
  const due: Array<
    Awaited<
      ReturnType<typeof prisma.familyScheduledCheckIn.findFirst>
    > & { member: { userId: string } }
  > = [];

  for (const { timezone } of zones) {
    let clock: ReturnType<typeof clockForZone>;
    try {
      clock = clockForZone(now, timezone);
    } catch {
      // Invalid timezone stored — skip rather than crash the whole scheduler.
      console.warn(`[scheduled-check-in] skipping invalid timezone: ${timezone}`);
      continue;
    }

    const rows = await prisma.familyScheduledCheckIn.findMany({
      where: {
        timezone,
        timeOfDay: clock.hhmm,
        OR: [
          { lastFiredAt: null },
          { lastFiredAt: { lt: clock.dayStartUtc } },
        ],
      },
      include: scheduledCheckInInclude,
    });
    due.push(...(rows as typeof due));
  }

  for (const schedule of due) {
    // Paused access skips the schedule without consuming it: lastFiredAt
    // stays untouched, so it resumes the day access does. Access is per
    // person per group (V1): a sponsored group whose plan lapsed, or an
    // individually funded group where this person has no Individual.
    const access = await getConnectionAccess(
      schedule.member.userId,
      schedule.circleId,
    );
    if (!access.allowed) continue;

    // Claim the schedule first so a crash mid-fire can't double-notify.
    await prisma.familyScheduledCheckIn.update({
      where: { id: schedule.id },
      data: { lastFiredAt: now },
    });

    try {
      // Daily is a reminder in both modes (master spec §11, R07 open).
      // A scheduled job never posts a check-in for someone: that would
      // tell the group something the person never did. The "automatic"
      // mode value is kept for existing rows until R07 is decided.
      await sendPushNotificationToUser({
        userId: schedule.member.userId,
        title: "Daily check-in",
        body: "It's time for your check-in. Open ALRT to check in.",
        data: {
          circleId: schedule.circleId,
          scheduledCheckInId: schedule.id,
        },
        type: PushNotificationType.familyScheduledCheckInPrompt,
      });
    } catch (error) {
      console.error(
        `Scheduled check-in ${schedule.id} failed to fire:`,
        error,
      );
    }
  }

  return due.length;
};

// ---------------------------------------------------------------------------
// Saved places
// ---------------------------------------------------------------------------

export const listPlaces = async (userId: string, circleId?: string) => {
  const membership = await requireMembership(userId, circleId);
  return prisma.familySavedPlace.findMany({
    where: { circleId: membership.circleId },
    include: { notificationPrefs: true },
    orderBy: { createdAt: "asc" },
  });
};

export const createPlace = async (
  userId: string,
  input: {
    name: string;
    icon?: FamilyPlaceIcon | undefined;
    latitude: number;
    longitude: number;
    radiusMeters?: number | undefined;
    address?: string | undefined;
  },
  circleId?: string,
) => {
  const membership = await requireMembership(userId, circleId);
  if (membership.role === "child") {
    throw new HttpError(403, "Children cannot manage places");
  }

  const place = await prisma.familySavedPlace.create({
    data: {
      circleId: membership.circleId,
      name: input.name,
      icon: input.icon ?? "other",
      latitude: input.latitude,
      longitude: input.longitude,
      radiusMeters: input.radiusMeters ?? 300,
      ...(input.address && { address: input.address }),
      createdById: membership.id,
    },
    include: { notificationPrefs: true },
  });

  await notifyCircle({
    circleId: membership.circleId,
    socketEvent: SocketEvent.familyCircleUpdate,
    socketData: { circleId: membership.circleId },
  });

  // Points & Badge Logic v1.1: a saved place earns 5, per place.
  await awardSavedPlace(userId, place.id);

  return place;
};

export const updatePlace = async (
  userId: string,
  placeId: string,
  input: {
    name?: string | undefined;
    icon?: FamilyPlaceIcon | undefined;
    latitude?: number | undefined;
    longitude?: number | undefined;
    radiusMeters?: number | undefined;
    address?: string | undefined;
  },
) => {
  const place = await prisma.familySavedPlace.findUnique({
    where: { id: placeId },
  });
  if (!place) throw new HttpError(404, "Place not found");

  const membership = await requireMembership(userId, place.circleId);
  if (membership.role === "child") {
    throw new HttpError(403, "Children cannot manage places");
  }

  const updated = await prisma.familySavedPlace.update({
    where: { id: place.id },
    data: {
      ...(input.name !== undefined && { name: input.name }),
      ...(input.icon !== undefined && { icon: input.icon }),
      ...(input.latitude !== undefined && { latitude: input.latitude }),
      ...(input.longitude !== undefined && { longitude: input.longitude }),
      ...(input.radiusMeters !== undefined && {
        radiusMeters: input.radiusMeters,
      }),
      ...(input.address !== undefined && { address: input.address }),
    },
    include: { notificationPrefs: true },
  });

  await notifyCircle({
    circleId: membership.circleId,
    socketEvent: SocketEvent.familyCircleUpdate,
    socketData: { circleId: membership.circleId },
  });

  return updated;
};

export const deletePlace = async (userId: string, placeId: string) => {
  const place = await prisma.familySavedPlace.findUnique({
    where: { id: placeId },
  });
  if (!place) throw new HttpError(404, "Place not found");

  const membership = await requireMembership(userId, place.circleId);
  if (membership.role === "child") {
    throw new HttpError(403, "Children cannot manage places");
  }

  await prisma.familySavedPlace.delete({ where: { id: place.id } });
  await notifyCircle({
    circleId: membership.circleId,
    socketEvent: SocketEvent.familyCircleUpdate,
    socketData: { circleId: membership.circleId },
  });
};

export const updatePlaceNotificationPref = async (
  userId: string,
  placeId: string,
  input: {
    subjectMemberId: string;
    notifyArrivals: boolean;
    notifyDepartures: boolean;
  },
) => {
  const place = await prisma.familySavedPlace.findUnique({
    where: { id: placeId },
  });
  if (!place) throw new HttpError(404, "Place not found");

  const membership = await requireMembership(userId, place.circleId);

  const subject = await prisma.familyMember.findFirst({
    where: { id: input.subjectMemberId, circleId: membership.circleId },
  });
  if (!subject) throw new HttpError(404, "Member not found in your circle");

  return prisma.familyPlaceNotificationPref.upsert({
    where: {
      placeId_subjectMemberId: {
        placeId: place.id,
        subjectMemberId: subject.id,
      },
    },
    create: {
      placeId: place.id,
      subjectMemberId: subject.id,
      notifyArrivals: input.notifyArrivals,
      notifyDepartures: input.notifyDepartures,
    },
    update: {
      notifyArrivals: input.notifyArrivals,
      notifyDepartures: input.notifyDepartures,
    },
  });
};

// ---------------------------------------------------------------------------
// SOS recipient presets (locked spec §28) — named lists owned by the
// SENDER, configured in advance, never during an emergency. A list may mix
// members across the owner's circles.
// ---------------------------------------------------------------------------

const MAX_SOS_LISTS = 4;

export const listSosLists = async (userId: string) => {
  await requireMembership(userId);
  const lists = await prisma.familySosList.findMany({
    where: { ownerUserId: userId },
    orderBy: { createdAt: "asc" },
  });
  // Each list says which ONE group it belongs to (V1: one group per SOS
  // list), or null with the reason when it needs repair: people from
  // several groups (made before this rule), or nobody left on it.
  const members = await prisma.familyMember.findMany({
    where: { id: { in: [...new Set(lists.flatMap((l) => l.memberIds))] } },
    select: { id: true, circleId: true },
  });
  const circleOf = new Map(members.map((m) => [m.id, m.circleId]));
  return lists.map((list) => {
    const circles = new Set(
      list.memberIds.map((id) => circleOf.get(id)).filter((c): c is string => !!c),
    );
    return {
      ...list,
      circleId: circles.size === 1 ? [...circles][0]! : null,
      needsRepair: circles.size > 1 ? "multipleGroups" : circles.size === 0 ? "empty" : null,
      missingCount: list.memberIds.filter((id) => !circleOf.has(id)).length,
    };
  });
};

/** Every recipient must be a member of one of the owner's circles. */
const assertSosListMembersValid = async (
  userId: string,
  memberIds: string[],
) => {
  if (memberIds.length === 0) return;
  const myCircles = await prisma.familyMember.findMany({
    where: { userId },
    select: { circleId: true },
  });
  const validCount = await prisma.familyMember.count({
    where: {
      id: { in: memberIds },
      circleId: { in: myCircles.map((m) => m.circleId) },
    },
  });
  if (validCount !== memberIds.length) {
    throw new HttpError(400, "Every recipient must be in one of your circles");
  }
  // V1 rule, the same one triggerSos enforces: one group per SOS list.
  const circles = await prisma.familyMember.findMany({
    where: { id: { in: memberIds } },
    select: { circleId: true },
    distinct: ["circleId"],
  });
  if (circles.length > 1) {
    throw new HttpError(
      422,
      "An SOS list can only name people in one group. Choose one group.",
      "SOS_PRESET_OTHER_GROUP",
    );
  }
};

export const createSosList = async (
  userId: string,
  input: {
    name: string;
    memberIds: string[];
    isDefault?: boolean | undefined;
  },
) => {
  await requireMembership(userId);

  const existing = await prisma.familySosList.count({
    where: { ownerUserId: userId },
  });
  if (existing >= MAX_SOS_LISTS) {
    throw new HttpError(
      400,
      `You can have at most ${MAX_SOS_LISTS} SOS lists`,
    );
  }

  const memberIds = [...new Set(input.memberIds)];
  await assertSosListMembersValid(userId, memberIds);

  // The first list becomes the default automatically.
  const isDefault = input.isDefault ?? existing === 0;

  return prisma.$transaction(async (tx) => {
    if (isDefault) {
      await tx.familySosList.updateMany({
        where: { ownerUserId: userId },
        data: { isDefault: false },
      });
    }
    return tx.familySosList.create({
      data: { ownerUserId: userId, name: input.name, memberIds, isDefault },
    });
  });
};

export const updateSosList = async (
  userId: string,
  sosListId: string,
  input: {
    name?: string | undefined;
    memberIds?: string[] | undefined;
    isDefault?: boolean | undefined;
  },
) => {
  const list = await prisma.familySosList.findFirst({
    where: { id: sosListId, ownerUserId: userId },
  });
  if (!list) throw new HttpError(404, "SOS list not found");

  const memberIds =
    input.memberIds === undefined ? undefined : [...new Set(input.memberIds)];
  if (memberIds !== undefined) {
    await assertSosListMembersValid(userId, memberIds);
  }

  return prisma.$transaction(async (tx) => {
    if (input.isDefault === true) {
      await tx.familySosList.updateMany({
        where: { ownerUserId: userId, id: { not: list.id } },
        data: { isDefault: false },
      });
    }
    return tx.familySosList.update({
      where: { id: list.id },
      data: {
        ...(input.name !== undefined && { name: input.name }),
        ...(memberIds !== undefined && { memberIds }),
        ...(input.isDefault !== undefined && { isDefault: input.isDefault }),
      },
    });
  });
};

export const deleteSosList = async (userId: string, sosListId: string) => {
  const list = await prisma.familySosList.findFirst({
    where: { id: sosListId, ownerUserId: userId },
  });
  if (!list) throw new HttpError(404, "SOS list not found");
  await prisma.familySosList.delete({ where: { id: list.id } });
  return { deleted: true };
};

/**
 * Removes departed members from every SOS list referencing them and tells
 * each list owner — lists never silently misrepresent their size (§28).
 */
export const pruneMembersFromSosLists = async (
  memberIds: string[],
  departedName?: string,
) => {
  if (memberIds.length === 0) return;
  const lists = await prisma.familySosList.findMany({
    where: { memberIds: { hasSome: memberIds } },
  });

  for (const list of lists) {
    const remaining = list.memberIds.filter((id) => !memberIds.includes(id));
    await prisma.familySosList.update({
      where: { id: list.id },
      data: { memberIds: remaining },
    });
    await sendPushNotificationToUser({
      userId: list.ownerUserId,
      title: 'SOS list updated',
      body:
        `${departedName ?? 'A member'} left a circle and was removed from ` +
        `"${list.name}". It now reaches ${remaining.length} ` +
        `${remaining.length === 1 ? 'person' : 'people'}.`,
      data: { sosListId: list.id },
      type: PushNotificationType.familyCircleUpdate,
    });
  }
};

// ---------------------------------------------------------------------------
// SOS
// ---------------------------------------------------------------------------

export type SosLocationMode = "none" | "once" | "live";
export type SosLocationPrecision = "precise" | "approximate";

/** How old a point may be and still be shown as where someone is now. */
export const SOS_POINT_MAX_AGE_MS = 2 * 60 * 1000;

export interface SosAudienceCandidate {
  memberId: string;
  userId: string;
  name: string;
  eligible: boolean;
  /** Why not eligible: needs ALRT + here, or the group's plan ended. */
  reason: "needs_individual" | "sponsorship_paused" | null;
  /** No device registered: the SOS reaches them in the app, but a push
   * notification may not arrive. Eligibility is never a delivery promise. */
  deliveryLimited: boolean;
}

export interface SosAudience {
  preset: {
    id: string;
    name: string;
    /** ok | outdated (names people who have left) | otherGroup | empty */
    state: "ok" | "outdated" | "otherGroup" | "empty";
    removedCount: number;
    otherGroupCount: number;
  } | null;
  candidates: SosAudienceCandidate[];
}

/**
 * Who an SOS from [membership] would reach right now, with or without a
 * preset. The SAME function backs the preview and the send, so what the
 * sender is shown is what the send enforces, re-checked at activation.
 */
export const resolveSosAudience = async (
  userId: string,
  membership: { id: string; circleId: string },
  sosListId?: string,
): Promise<SosAudience> => {
  let preset: SosAudience["preset"] = null;
  let memberIds: string[] | null = null;
  if (sosListId) {
    const list = await prisma.familySosList.findFirst({
      where: { id: sosListId, ownerUserId: userId },
    });
    if (!list) throw new HttpError(404, "SOS list not found");
    const listed = await prisma.familyMember.findMany({
      where: { id: { in: list.memberIds } },
      select: { id: true, circleId: true },
    });
    const otherGroupCount = listed.filter((m) => m.circleId !== membership.circleId).length;
    const removedCount = list.memberIds.length - listed.length;
    const inGroup = listed.filter((m) => m.circleId === membership.circleId && m.id !== membership.id);
    preset = {
      id: list.id,
      name: list.name,
      state:
        otherGroupCount > 0
          ? "otherGroup"
          : inGroup.length === 0
            ? "empty"
            : removedCount > 0
              ? "outdated"
              : "ok",
      removedCount,
      otherGroupCount,
    };
    memberIds = inGroup.map((m) => m.id);
  }
  const members = await prisma.familyMember.findMany({
    where: {
      circleId: membership.circleId,
      id: memberIds ? { in: memberIds } : { not: membership.id },
    },
    orderBy: { createdAt: "asc" },
    select: {
      id: true,
      userId: true,
      nickname: true,
      user: { select: { name: true, _count: { select: { devices: true } } } },
    },
  });
  const candidates: SosAudienceCandidate[] = [];
  const seen = new Set<string>();
  for (const m of members) {
    if (m.userId === userId || seen.has(m.userId)) continue;
    seen.add(m.userId);
    const access = await getConnectionAccess(m.userId, membership.circleId);
    candidates.push({
      memberId: m.id,
      userId: m.userId,
      name: m.nickname || m.user.name || "Family member",
      eligible: access.allowed,
      reason: access.allowed
        ? null
        : access.reason === "sponsorship_paused"
          ? "sponsorship_paused"
          : "needs_individual",
      deliveryLimited: m.user._count.devices === 0,
    });
  }
  return { preset, candidates };
};

/**
 * GET /api/family/sos/preview: exactly who an SOS would reach now, and
 * why anyone is left out. Never a delivery promise.
 */
export const previewSos = async (
  userId: string,
  sosListId?: string,
  circleId?: string,
) => {
  const membership = await requireMembership(userId, circleId);
  const access = await getConnectionAccess(userId, membership.circleId);
  const audience = await resolveSosAudience(userId, membership, sosListId);
  const eligible = audience.candidates.filter((c) => c.eligible);
  const state = !access.allowed
    ? "senderNoAccess"
    : audience.preset && (audience.preset.state === "otherGroup" || audience.preset.state === "empty")
      ? "presetInvalid"
      : audience.candidates.length === 0
        ? "noPeople"
        : eligible.length === 0
          ? "noneEligible"
          : "ok";
  return {
    circleId: membership.circleId,
    state,
    senderAccess: access,
    preset: audience.preset,
    recipients: eligible.map((c) => ({
      memberId: c.memberId,
      name: c.name,
      deliveryLimited: c.deliveryLimited,
    })),
    excluded: audience.candidates
      .filter((c) => !c.eligible)
      .map((c) => ({ memberId: c.memberId, name: c.name, reason: c.reason })),
  };
};

/** The explicit per-SOS location mode, from the new field or the old pair. */
export const sosLocationModeOf = (input: {
  locationMode?: SosLocationMode | undefined;
  isLive: boolean;
  latitude?: number | undefined;
  longitude?: number | undefined;
}): SosLocationMode => {
  if (input.locationMode) return input.locationMode;
  if (input.isLive) return "live";
  return input.latitude !== undefined && input.longitude !== undefined ? "once" : "none";
};

/**
 * The precision an SOS starts with. The sender's explicit choice on the SOS
 * screen wins: SOS consent is its own consent, separate from ordinary group
 * sharing, and "Off" for ordinary sharing is not turned into "approximate"
 * here. Only when no choice was sent (older apps) is it taken from the
 * group setting: exact for "precise", suburb only otherwise.
 */
export const sosPrecisionFor = (
  sharingLevel: string,
  requested?: SosLocationPrecision,
): SosLocationPrecision =>
  requested ?? (sharingLevel === "precise" ? "precise" : "approximate");

const suburbLabelFor = async (latitude: number, longitude: number) => {
  try {
    const address = await convertLatLngToAddress(latitude, longitude);
    return address ? toSuburbLabel(address) : null;
  } catch {
    return null;
  }
};

/**
 * Ends every running SOS sent by [memberId] the way a stand-down does:
 * coordinates cleared, the live trail deleted, and that SOS's current
 * audience told over the socket (familySosResolved) so no phone keeps a
 * live strip or map dot. Used when a new SOS replaces the old one and
 * when the sender leaves or is removed. No push: the caller decides.
 */
const endSosEventsOf = async (
  memberId: string,
  status: "resolved" | "cancelled",
  endedByMemberId: string | null,
) => {
  const running = await prisma.familySosEvent.findMany({
    where: { memberId, status: "active" },
    include: {
      member: { select: memberIdentitySelect },
      responses: { include: { member: { select: memberIdentitySelect } } },
    },
  });
  if (running.length === 0) return;
  const now = new Date();
  await prisma.familySosEvent.updateMany({
    where: { id: { in: running.map((sos) => sos.id) } },
    data: {
      status,
      resolvedAt: now,
      endedByMemberId,
      latitude: null,
      longitude: null,
      locationLabel: null,
    },
  });
  for (const sos of running) {
    await prisma.familyLocationPing.deleteMany({
      where: {
        OR: [
          { sosEventId: sos.id },
          { memberId, createdAt: { gte: sos.createdAt } },
        ],
      },
    });
    sendSocketEventToUsers({
      userIds: await sosAudienceUserIds(sos),
      event: SocketEvent.familySosResolved,
      data: {
        ...sos,
        status,
        resolvedAt: now,
        endedByMemberId,
        latitude: null,
        longitude: null,
        locationLabel: null,
      },
    });
  }
};

export const triggerSos = async (
  userId: string,
  input: {
    latitude?: number | undefined;
    longitude?: number | undefined;
    sosListId?: string | undefined;
    isLive: boolean;
    locationMode?: SosLocationMode | undefined;
    locationPrecision?: SosLocationPrecision | undefined;
    locationCapturedAt?: string | undefined;
    locationAccuracyM?: number | undefined;
  },
  circleId?: string,
) => {
  // Everything is validated BEFORE any location write, notification or
  // broadcast: membership, access, the preset, at least one eligible
  // recipient and the location choice. A refused SOS changes nothing and
  // tells nobody; its point is never stored.
  const membership = await requireMembership(userId, circleId);
  // SOS is a covered connection feature (V1 access model), per person and
  // per group. Ending an SOS is never gated.
  await assertConnectionAccess(userId, membership.circleId);

  const mode = sosLocationModeOf(input);
  if ((mode === "live") !== input.isLive) {
    throw new HttpError(400, "isLive must match the location choice");
  }
  const hasPoint =
    mode !== "none" && input.latitude !== undefined && input.longitude !== undefined;
  let capturedAt: Date | null = null;
  if (hasPoint && input.locationCapturedAt) {
    capturedAt = new Date(input.locationCapturedAt);
    if (Number.isNaN(capturedAt.getTime()) || capturedAt.getTime() > Date.now() + 60_000) {
      throw new HttpError(400, "The location time is not valid");
    }
  }

  // The audience (master spec §12): with a preset, exactly that list's
  // members; without one, everyone else in this group. Either way only
  // people in THIS group who currently have access here. A preset naming
  // someone in another group is refused, not widened or quietly trimmed.
  const audience = await resolveSosAudience(userId, membership, input.sosListId);
  const listName = audience.preset?.name ?? null;
  if (audience.preset?.state === "otherGroup") {
    throw new HttpError(
      422,
      `"${audience.preset.name}" includes people from another group. Edit it so it only names people in this group, or send to everyone in this group.`,
      "SOS_PRESET_OTHER_GROUP",
      { sosListId: audience.preset.id },
    );
  }
  const recipientUserIds = audience.candidates.filter((c) => c.eligible).map((c) => c.userId);
  if (recipientUserIds.length === 0) {
    const presetEmpty = audience.preset?.state === "empty";
    throw new HttpError(
      422,
      presetEmpty
        ? `No one on "${listName}" is in this group any more. Edit the list first. If you are in immediate danger, call your local emergency number.`
        : audience.candidates.length === 0
          ? "Add someone first. You need at least one other person to send an SOS. If you are in immediate danger, call your local emergency number."
          : listName
            ? `No one on "${listName}" can receive an SOS right now. Edit the list first. If you are in immediate danger, call your local emergency number.`
            : "No one in this group can receive an SOS right now. If you are in immediate danger, call your local emergency number.",
      "NO_SOS_RECIPIENTS",
      {
        hasCandidates: audience.candidates.length > 0,
        ...(audience.preset && { sosListId: audience.preset.id, presetState: audience.preset.state }),
      },
    );
  }

  // --- validated: side effects start here ---------------------------------

  // A member has at most one active SOS: the previous one is replaced.
  // It ends exactly as a stand-down does: its trail is wiped and its own
  // audience is told it ended (socket only; the new SOS brings the push).
  await endSosEventsOf(membership.id, "cancelled", membership.id);

  const senderUser = await prisma.user.findUnique({
    where: { id: userId },
    select: { name: true },
  });

  // Location comes only from this SOS itself, at the precision allowed,
  // and stays inside this SOS's audience: it never writes the group's
  // snapshot channel. "approximate" keeps a suburb label and discards the
  // coordinates. No point sent means no location (never a stored one).
  const precision = sosPrecisionFor(membership.sharingLevel, input.locationPrecision);
  const label = hasPoint ? await suburbLabelFor(input.latitude!, input.longitude!) : null;
  // The chosen precision is consent, not a location, so it is stored
  // whether or not a starting point came with this SOS (finding 1, review
  // of 28bdec1): starting Live with no GPS fix yet must not leave the SOS
  // to fall back to the group's ordinary sharing level on the first later
  // point. locationMode is stored unconditionally for the same reason.
  const sos = await prisma.familySosEvent.create({
    data: {
      circleId: membership.circleId,
      memberId: membership.id,
      isLive: input.isLive,
      recipientUserIds,
      audienceRestricted: true,
      // Kept so "Past SOS" can still name the sender after they leave.
      senderName: membership.nickname || senderUser?.name || null,
      locationMode: mode,
      locationPrecision: precision,
      // Stored from the start so every read can show "Live until".
      liveUntil: new Date(Date.now() + SOS_MAX_DURATION_MS),
      ...(hasPoint && {
        locationCapturedAt: capturedAt ?? new Date(),
        ...(input.locationAccuracyM !== undefined && { locationAccuracyM: input.locationAccuracyM }),
        ...(label && { locationLabel: label }),
        ...(precision === "precise" && { latitude: input.latitude!, longitude: input.longitude! }),
      }),
    },
    include: {
      member: { select: memberIdentitySelect },
      responses: true,
    },
  });
  if (hasPoint && precision === "precise") {
    await prisma.familyLocationPing.create({
      data: {
        memberId: membership.id,
        sosEventId: sos.id,
        latitude: input.latitude!,
        longitude: input.longitude!,
        ...(input.locationAccuracyM !== undefined && { accuracy: input.locationAccuracyM }),
      },
    });
  }

  const memberName =
    sos.member?.nickname || sos.member?.user.name || "A family member";
  const title = `🆘 ${memberName} triggered SOS`;
  // No suburb on the lock screen: where they are is inside the app, for
  // the audience only, after a tap.
  const body = "Open ALRT to see their SOS and respond.";
  const data = {
    circleId: membership.circleId,
    sosEventId: sos.id,
    ...(listName && { sosListName: listName }),
  };

  // Only the stored audience is told, by socket and push. A queued push is
  // not a delivery: the app shows "seen" only from an explicit response.
  sendSocketEventToUsers({
    userIds: [userId, ...recipientUserIds],
    event: SocketEvent.familySos,
    data: sos,
  });
  await Promise.allSettled(
    recipientUserIds.map((recipientUserId) =>
      sendPushNotificationToUser({
        userId: recipientUserId,
        title,
        body,
        data,
        type: PushNotificationType.familySos,
        urgent: true,
      }),
    ),
  );

  return sos;
};

/**
 * Changes what a RUNNING SOS shares, effective at once for new points, live
 * broadcasts, what recipients can read, and what was already stored:
 * - mode "none": sharing stops; the stored point, label and trail are
 *   deleted and recipients are told there is no location;
 * - precision "approximate": coordinates and the precise trail are
 *   deleted; only a suburb label remains;
 * - mode "once": live updates stop; the last point stays.
 * The sender may also widen it again explicitly here. A location update
 * never changes consent (recordSosLocation only reads it).
 */
export const setSosLocationConsent = async (
  sosEventId: string,
  change: { mode?: SosLocationMode | undefined; precision?: SosLocationPrecision | undefined },
  opts: { actingUserId?: string; reduceOnly?: boolean } = {},
) => {
  const sos = await prisma.familySosEvent.findUnique({
    where: { id: sosEventId },
    include: { member: { select: { userId: true, sharingLevel: true } } },
  });
  if (!sos || !sos.member || (opts.actingUserId && sos.member.userId !== opts.actingUserId)) {
    throw new HttpError(404, "SOS event not found");
  }
  if (sos.status !== "active") throw new HttpError(409, "This SOS has ended");
  const curMode: SosLocationMode =
    (sos.locationMode as SosLocationMode | null) ?? (sos.isLive ? "live" : sos.latitude != null ? "once" : "none");
  const curPrecision: SosLocationPrecision =
    (sos.locationPrecision as SosLocationPrecision | null) ?? sosPrecisionFor(sos.member.sharingLevel);
  const rank = { none: 0, once: 1, live: 2 } as const;
  let mode = change.mode ?? curMode;
  let precision = change.precision ?? curPrecision;
  if (opts.reduceOnly) {
    if (rank[mode] > rank[curMode]) mode = curMode;
    if (precision === "precise" && curPrecision === "approximate") precision = "approximate";
  }
  const stop = mode === "none";
  const dropPrecise = stop || precision === "approximate";
  // The row update and the trail purge must land as one unit (finding 2,
  // review of 28bdec1): a concurrent recordSosLocation that is mid-flight
  // (e.g. paused in an address lookup) must never insert a point between
  // this update and its own ping cleanup. Postgres's row lock on the
  // FamilySosEvent update serializes against recordSosLocation's own
  // guarded, transactional write to the same row, so whichever commits
  // first fully finishes - trail included - before the other proceeds.
  const updated = await prisma.$transaction(async (tx) => {
    const row = await tx.familySosEvent.update({
      where: { id: sos.id },
      data: {
        locationMode: mode,
        isLive: mode === "live",
        locationPrecision: precision,
        ...(dropPrecise && { latitude: null, longitude: null }),
        ...(stop && {
          locationLabel: null,
          locationCapturedAt: null,
          locationAccuracyM: null,
        }),
      },
      include: {
        member: { select: memberIdentitySelect },
        responses: { include: { member: { select: memberIdentitySelect } } },
      },
    });
    if (dropPrecise) {
      await tx.familyLocationPing.deleteMany({ where: { sosEventId: sos.id } });
    }
    return row;
  });
  sendSocketEventToUsers({
    userIds: await sosAudienceUserIds(updated),
    event: SocketEvent.familySosLocation,
    data: {
      sosEventId: sos.id,
      latitude: updated.latitude,
      longitude: updated.longitude,
      locationLabel: updated.locationLabel,
      locationCapturedAt: updated.locationCapturedAt,
      locationPrecision: precision,
      locationMode: mode,
    },
  });
  return updated;
};

/**
 * PROVISIONAL precedence (open decision R12): lowering ordinary group
 * sharing while an SOS runs also narrows that SOS, never widens it:
 * "approximate" -> suburb only; "alerts only" or "off" -> SOS location
 * stops. The sender can re-enable sharing for that SOS explicitly.
 */
const narrowRunningSosFor = async (memberId: string, level: string) => {
  const running = await prisma.familySosEvent.findMany({
    where: { memberId, status: "active" },
    select: { id: true },
  });
  for (const sos of running) {
    await setSosLocationConsent(
      sos.id,
      level === "approximate"
        ? { precision: "approximate" }
        : level === "off" || level === "alertsOnly"
          ? { mode: "none" }
          : {},
      { reduceOnly: true },
    );
  }
};

/**
 * One live point for the sender's own running SOS. Goes to that SOS's
 * audience only (socket + the SOS row + its trail) and never to the
 * group's snapshot channel. Only a live SOS takes points, only while it
 * runs (1-hour limit, extendable by the sender), only fresh points, at the SOS's precision.
 */
export const recordSosLocation = async (
  userId: string,
  sosEventId: string,
  input: {
    latitude: number;
    longitude: number;
    accuracy?: number | undefined;
    capturedAt?: string | undefined;
  },
) => {
  const sos = await prisma.familySosEvent.findUnique({
    where: { id: sosEventId },
    include: { member: { select: { userId: true, sharingLevel: true } } },
  });
  if (!sos || !sos.member || sos.member.userId !== userId) {
    throw new HttpError(404, "SOS event not found");
  }
  if (sos.status !== "active" || sosExpiresAt(sos).getTime() <= Date.now()) {
    throw new HttpError(409, "This SOS has ended, so live sharing has stopped");
  }
  const live = sos.locationMode ? sos.locationMode === "live" : sos.isLive;
  if (!live) {
    throw new HttpError(409, "Live location was not chosen for this SOS");
  }
  const capturedAt = input.capturedAt ? new Date(input.capturedAt) : new Date();
  if (
    Number.isNaN(capturedAt.getTime()) ||
    capturedAt.getTime() > Date.now() + 60_000 ||
    capturedAt.getTime() < Date.now() - SOS_POINT_MAX_AGE_MS
  ) {
    throw new HttpError(400, "Live points must be current");
  }
  // suburbLabelFor is a slow address lookup; the sender's consent (or the
  // SOS itself) can change while it is in flight (finding 2, review of
  // 28bdec1: an upload can read Live/Exact permission, pause during the
  // lookup, then restore and broadcast exact location after Stop or
  // Suburb only completes). Apply the point only if the row is still
  // exactly as read - guarded by updatedAt, atomically with the ping it
  // creates - and if a concurrent consent change (or SOS end) beat us to
  // it, re-check what is current now and act on THAT, once, never the
  // stale wider permission.
  const label = await suburbLabelFor(input.latitude, input.longitude);

  const applyPoint = async (row: typeof sos) => {
    const precision =
      (row.locationPrecision as SosLocationPrecision | null) ??
      sosPrecisionFor(row.member?.sharingLevel ?? "precise");
    return prisma.$transaction(async (tx) => {
      const guarded = await tx.familySosEvent.updateMany({
        where: { id: sosEventId, updatedAt: row.updatedAt, status: "active" },
        data: {
          locationPrecision: precision,
          locationCapturedAt: capturedAt,
          ...(input.accuracy !== undefined && { locationAccuracyM: input.accuracy }),
          ...(label && { locationLabel: label }),
          ...(precision === "precise" && { latitude: input.latitude, longitude: input.longitude }),
        },
      });
      if (guarded.count === 0) return null;
      if (precision === "precise") {
        await tx.familyLocationPing.create({
          data: {
            memberId: row.memberId!,
            sosEventId: row.id,
            latitude: input.latitude,
            longitude: input.longitude,
            ...(input.accuracy !== undefined && { accuracy: input.accuracy }),
          },
        });
      }
      const updated = await tx.familySosEvent.findUniqueOrThrow({
        where: { id: sosEventId },
        include: {
          member: { select: memberIdentitySelect },
          responses: { include: { member: { select: memberIdentitySelect } } },
        },
      });
      return { updated, precision };
    });
  };

  let result = await applyPoint(sos);
  if (!result) {
    const fresh = await prisma.familySosEvent.findUnique({
      where: { id: sosEventId },
      include: { member: { select: { userId: true, sharingLevel: true } } },
    });
    if (!fresh || fresh.status !== "active") {
      throw new HttpError(409, "This SOS has ended, so live sharing has stopped");
    }
    const freshLive = fresh.locationMode ? fresh.locationMode === "live" : fresh.isLive;
    if (!freshLive) {
      throw new HttpError(409, "Live location was not chosen for this SOS");
    }
    result = await applyPoint(fresh);
    if (!result) {
      throw new HttpError(409, "This SOS's sharing changed while sending; try again");
    }
  }

  const { updated, precision } = result;
  sendSocketEventToUsers({
    userIds: await sosAudienceUserIds(updated),
    event: SocketEvent.familySosLocation,
    data: {
      sosEventId: sos.id,
      latitude: updated.latitude,
      longitude: updated.longitude,
      locationLabel: updated.locationLabel,
      locationCapturedAt: updated.locationCapturedAt,
      locationPrecision: precision,
    },
  });
  return { accepted: true, precision };
};

/**
 * Prisma filter: SOS events [userId] may see. New events are visible to
 * their sender and stored recipients only; events from before the stored
 * audience existed keep their old whole-group visibility.
 */
const sosVisibleTo = (userId: string) => ({
  OR: [
    { audienceRestricted: false },
    { recipientUserIds: { has: userId } },
    { member: { userId } },
  ],
});

/**
 * Prisma filter: an "active" SOS that is still within its liveUntil (or,
 * for older rows with none stored, within 1 hour of the start). The lapse
 * sweep runs every minute; reads never show one past its end meanwhile.
 */
const sosNotLapsed = () => {
  const now = Date.now();
  return {
    OR: [
      { liveUntil: { gt: new Date(now) } },
      { liveUntil: null, createdAt: { gt: new Date(now - SOS_MAX_DURATION_MS) } },
    ],
  };
};

/** Throws 404 unless [userId] is the sender or in the stored audience. */
const assertSosAudience = (
  sos: { audienceRestricted: boolean; recipientUserIds: string[] },
  userId: string,
  senderUserId: string,
) => {
  if (!sos.audienceRestricted) return;
  if (userId === senderUserId || sos.recipientUserIds.includes(userId)) return;
  throw new HttpError(404, "SOS event not found");
};

/**
 * Who is told about changes to this SOS (never the whole group by
 * default): the stored audience, narrowed to people still in the group.
 * Someone who left or was removed gets no further live points, responses
 * or "ended" notice, even if the stored list still names them.
 */
const sosAudienceUserIds = async (sos: {
  circleId: string;
  audienceRestricted: boolean;
  recipientUserIds: string[];
  member: { user: { id: string } } | { userId: string } | null;
}) => {
  const current = await getCircleUserIds(sos.circleId);
  if (!sos.audienceRestricted) return current;
  const senderId = !sos.member
    ? null
    : "userId" in sos.member
      ? sos.member.userId
      : sos.member.user.id;
  const stillHere = new Set(current);
  return [...(senderId ? [senderId] : []), ...sos.recipientUserIds].filter((id) =>
    stillHere.has(id),
  );
};

/**
 * What the sender is told their audience can see, from this SOS's own
 * stored choice (locationMode none | once | live, precise | approximate).
 */
export const sosSharingNote = (sos: {
  locationMode: string | null;
  locationPrecision: string | null;
  isLive: boolean;
  latitude: number | null;
  locationLabel: string | null;
}): string => {
  const mode =
    sos.locationMode ??
    (sos.isLive ? "live" : sos.latitude != null || sos.locationLabel ? "once" : "none");
  const suburb = sos.locationPrecision === "approximate";
  if (mode === "live") {
    return suburb
      ? "They can see your live suburb, not your exact location."
      : "They can see your live location.";
  }
  if (mode === "once") {
    return suburb
      ? "They can see the suburb you shared."
      : "They can see the location you shared.";
  }
  return "Your location is not being shared.";
};

export const respondToSos = async (
  userId: string,
  sosEventId: string,
  type: FamilySosResponseType,
) => {
  const sos = await prisma.familySosEvent.findUnique({
    where: { id: sosEventId },
    include: {
      member: {
        include: { user: { select: { id: true, name: true } } },
      },
    },
  });
  if (!sos || !sos.member) throw new HttpError(404, "SOS event not found");
  const sender = sos.member;

  const membership = await requireMembership(userId, sos.circleId);
  assertSosAudience(sos, userId, sender.user.id);
  // Late acknowledgments are blocked: once an SOS has ended its response
  // list is a closed record, so history shows exactly who saw it while
  // it ran and nobody can add to it afterwards.
  if (sos.status !== "active") {
    throw new HttpError(
      400,
      "This SOS has ended, so it can no longer be acknowledged",
    );
  }
  if (sos.memberId === membership.id) {
    throw new HttpError(400, "You cannot respond to your own SOS");
  }

  const response = await prisma.familySosResponse.upsert({
    where: {
      sosEventId_memberId_type: {
        sosEventId: sos.id,
        memberId: membership.id,
        type,
      },
    },
    create: { sosEventId: sos.id, memberId: membership.id, type },
    update: {},
    include: { member: { select: memberIdentitySelect } },
  });

  // Only "I've seen this" is ever told to anyone. "onMyWay" and "called"
  // stay accepted for older apps and history, but they produce no
  // user-facing push or wording (frontend/CLAUDE.md: "On my way" is
  // removed from the flow entirely).
  if (type !== "seen") return response;

  const responderName =
    response.member.nickname ||
    response.member.user.name ||
    "A family member";

  // The person IN SOS gets their own directed message: knowing who has
  // seen it is the whole point of responding (product owner 2026-08-07).
  // Socket first so the open app updates instantly, then the push for a
  // pocketed phone. The body says only what this SOS actually shares.
  sendSocketEventToUsers({
    userIds: [sender.user.id],
    event: SocketEvent.familySosResponse,
    data: response,
  });
  await sendPushNotificationToUser({
    userId: sender.user.id,
    title: `${responderName} has seen your SOS`,
    body: sosSharingNote(sos),
    data: { circleId: membership.circleId, sosEventId: sos.id },
    type: PushNotificationType.familySosResponse,
  });

  // The rest of this SOS's audience (never people outside it) gets the
  // third-person update.
  const audience = await sosAudienceUserIds(sos);
  await notifyUsers({
    userIds: audience.filter((id) => id !== userId && id !== sender.user.id),
    title: "SOS update",
    body: `${responderName} has seen the SOS`,
    data: { circleId: membership.circleId, sosEventId: sos.id },
    type: PushNotificationType.familySosResponse,
    socketEvent: SocketEvent.familySosResponse,
    socketData: response,
  });

  return response;
};

/**
 * The live trail behind an SOS, for circle members watching the map.
 *
 * Only points since the SOS started, only while the event exists: after
 * stand-down the rows are already deleted (locked spec), so this endpoint
 * cannot leak a wiped trail. Caller must be in the event's circle.
 */
export const getSosTrail = async (userId: string, sosEventId: string) => {
  const sos = await prisma.familySosEvent.findUnique({
    where: { id: sosEventId },
    select: {
      id: true,
      circleId: true,
      memberId: true,
      createdAt: true,
      status: true,
      audienceRestricted: true,
      recipientUserIds: true,
      member: { select: { userId: true } },
    },
  });
  if (!sos || !sos.memberId || !sos.member) throw new HttpError(404, "SOS event not found");

  const membership = await prisma.familyMember.findFirst({
    where: { userId, circleId: sos.circleId },
    select: { id: true },
  });
  if (!membership) {
    throw new HttpError(403, "You are not a member of this circle");
  }
  // Only the sender and the SOS's own audience see the trail.
  assertSosAudience(sos, userId, sos.member.userId);

  // Stand-down wipes the trail (locked spec), so a resolved SOS has no
  // trail to serve. Without this gate, a point shared AFTER stand-down
  // (an ordinary check-in) would come back dressed as trail data for an
  // event whose trail is supposed to be gone.
  if (sos.status !== "active") {
    return { sosEventId: sos.id, points: [] };
  }

  // New events: exactly the points shared into THIS SOS. Older events
  // keep the old definition (points since it started).
  const points = await prisma.familyLocationPing.findMany({
    where: sos.audienceRestricted
      ? { sosEventId: sos.id }
      : { memberId: sos.memberId, createdAt: { gte: sos.createdAt } },
    orderBy: { createdAt: "asc" },
    select: {
      latitude: true,
      longitude: true,
      isMoving: true,
      createdAt: true,
    },
  });
  return { sosEventId: sos.id, points };
};

export const resolveSos = async (userId: string, sosEventId: string) => {
  const sos = await prisma.familySosEvent.findUnique({
    where: { id: sosEventId },
    include: {
      member: { include: { user: { select: { id: true, name: true } } } },
    },
  });
  if (!sos || !sos.member) throw new HttpError(404, "SOS event not found");
  const sender = sos.member;

  const membership = await requireMembership(userId, sos.circleId);
  assertSosAudience(sos, userId, sender.user.id);
  if (sos.status !== "active") return sos;

  // The person who sent the SOS can end it, and so can the group host
  // (role "owner"). Nobody else. endedByMemberId records who did it so
  // history says who ended it.
  const isSender = sos.memberId === membership.id;
  const isHost = membership.role === "owner";
  if (!isSender && !isHost) {
    throw new HttpError(403, "Only the person who sent the SOS or the group host can end it");
  }

  // Ending also wipes the trigger position now, exactly as the 1-hour
  // auto-end already does (endLapsedSosEvents) - the ended row keeps
  // who/when/how long, never where. The stored status value stays
  // "resolved" for existing clients; it is never shown as "resolved".
  const resolved = await prisma.familySosEvent.update({
    where: { id: sos.id },
    data: {
      status: "resolved",
      resolvedAt: new Date(),
      endedByMemberId: membership.id,
      latitude: null,
      longitude: null,
      locationLabel: null,
    },
    // With the member, so every phone can still tell whose SOS ended
    // (the sender's own reads "Your SOS has ended", never a stranger's).
    include: {
      member: { select: memberIdentitySelect },
      responses: { include: { member: { select: memberIdentitySelect } } },
    },
  });

  // Stand-down wipes the trail (locked spec): every live-share point from
  // this event is deleted now, not archived, not left to the 24h prune.
  // History keeps only the time and duration.
  await prisma.familyLocationPing.deleteMany({
    where: { memberId: sender.id, createdAt: { gte: sos.createdAt } },
  });

  const memberName =
    sender.nickname || sender.user.name || "A family member";

  // Factual ending wording (master spec §12): never "safe" or "resolved".
  // Sender's own end: "<Name> ended their SOS." Host's end: "<Host> ended
  // <Name>'s SOS." so the audience knows who stood it down.
  const hostName = isSender
    ? null
    : membership.nickname ||
      (await prisma.user.findUnique({ where: { id: userId }, select: { name: true } }))?.name ||
      "The group host";
  const body = isSender
    ? `${memberName} ended their SOS.`
    : `${hostName} ended ${memberName}'s SOS.`;
  const audience = await sosAudienceUserIds(sos);
  await notifyUsers({
    userIds: audience.filter((id) => id !== userId),
    title: "SOS ended",
    body,
    data: { circleId: membership.circleId, sosEventId: sos.id },
    type: PushNotificationType.familySosResolved,
    socketEvent: SocketEvent.familySosResolved,
    socketData: resolved,
  });
  // The sender's own other devices close their SOS screen too.
  sendSocketEventToUsers({
    userIds: [userId],
    event: SocketEvent.familySosResolved,
    data: resolved,
  });

  return resolved;
};

/**
 * Locked spec: an SOS (and its live share) lasts 1 hour. The sender can
 * confirm to extend it by another hour (extendSos); nobody else can.
 * Original wording: SOS live share caps at 4 hours. An SOS that is never stood
 * down by hand must stand itself down, or a phone that goes quiet keeps
 * sharing a location forever: the 1-hour purge only touches events with a
 * `resolvedAt`, so an event left active is never swept at all.
 *
 * Same shape as endLapsedJourneys: mark it resolved, wipe the coordinates,
 * and delete the live-share trail the way a manual stand-down does. History
 * keeps only the time and the duration.
 */
export const SOS_MAX_DURATION_MS = 60 * 60 * 1000;

/** Hard ceiling (locked spec): however often it is extended, an SOS can run
 * for 4 hours at most from its createdAt. */
export const SOS_TOTAL_CAP_MS = 4 * 60 * 60 * 1000;

/** When this SOS stands itself down: 1 hour from the start, or from the
 * sender's latest confirmation to keep it going. */
export const sosExpiresAt = (sos: {
  createdAt: Date;
  liveUntil?: Date | null;
}): Date =>
  sos.liveUntil ?? new Date(sos.createdAt.getTime() + SOS_MAX_DURATION_MS);

/** Sender confirms the SOS should keep going: another hour from now, never
 * past SOS_TOTAL_CAP_MS (4 hours) from the start (409 MAX_DURATION). */
export const extendSos = async (userId: string, sosEventId: string) => {
  const sos = await prisma.familySosEvent.findUnique({
    where: { id: sosEventId },
    include: { member: { select: { userId: true } } },
  });
  if (!sos || !sos.member || sos.member.userId !== userId) {
    throw new HttpError(404, "SOS event not found");
  }
  if (sos.status !== "active" || sosExpiresAt(sos).getTime() <= Date.now()) {
    throw new HttpError(409, "This SOS has ended");
  }
  const newLiveUntil = new Date(Date.now() + SOS_MAX_DURATION_MS);
  if (newLiveUntil.getTime() > sos.createdAt.getTime() + SOS_TOTAL_CAP_MS) {
    throw new HttpError(409, "SOS can run for 4 hours at most.", "MAX_DURATION");
  }
  const updated = await prisma.familySosEvent.update({
    where: { id: sos.id },
    data: { liveUntil: newLiveUntil },
    include: {
      member: { select: memberIdentitySelect },
      responses: { include: { member: { select: memberIdentitySelect } } },
    },
  });
  // Every open screen (the sender's other devices and the audience) moves
  // its "Live until" and keeps the SOS running past the old end.
  sendSocketEventToUsers({
    userIds: await sosAudienceUserIds(updated),
    event: SocketEvent.familySos,
    data: withLiveUntil(updated),
  });
  return updated;
};

/** A running SOS as the app reads it: liveUntil always filled in (older
 * rows stored null and end 1 hour after the start). */
const withLiveUntil = <T extends { createdAt: Date; liveUntil?: Date | null }>(
  sos: T,
): T & { liveUntil: Date } => ({ ...sos, liveUntil: sosExpiresAt(sos) });

/** How long before liveUntil the sender is reminded. */
export const SOS_ENDING_SOON_LEAD_MS = 10 * 60 * 1000;

/**
 * "Your SOS ends in 10 minutes": one push to the SOS SENDER (never the
 * audience) about 10 minutes before liveUntil, so they can extend it by an
 * hour or end it. Runs every minute from the scheduler. Sent once per SOS
 * per liveUntil value: endingSoonNotifiedFor records the liveUntil that was
 * reminded about, and an extension moves liveUntil past it, so the next
 * hour gets its own reminder. The marker is claimed with a conditional
 * update before the push, so two overlapping runs never both send.
 */
export const remindSosEndingSoon = async (): Promise<number> => {
  const now = Date.now();
  const horizon = new Date(now + SOS_ENDING_SOON_LEAD_MS);
  const legacyStartCutoff = new Date(
    now + SOS_ENDING_SOON_LEAD_MS - SOS_MAX_DURATION_MS,
  );
  const candidates = await prisma.familySosEvent.findMany({
    where: {
      status: "active",
      OR: [
        { liveUntil: { gt: new Date(now), lte: horizon } },
        { liveUntil: null, createdAt: { lte: legacyStartCutoff } },
      ],
    },
    select: {
      id: true,
      circleId: true,
      createdAt: true,
      liveUntil: true,
      endingSoonNotifiedFor: true,
      member: { select: { userId: true } },
    },
  });

  let sent = 0;
  for (const sos of candidates) {
    const until = sosExpiresAt(sos);
    if (until.getTime() <= now) continue; // the lapse sweep ends it
    if (sos.endingSoonNotifiedFor?.getTime() === until.getTime()) continue;
    const claimed = await prisma.familySosEvent.updateMany({
      where: {
        id: sos.id,
        status: "active",
        liveUntil: sos.liveUntil,
        endingSoonNotifiedFor: sos.endingSoonNotifiedFor,
      },
      data: {
        endingSoonNotifiedFor: until,
        // Older rows get their implicit end stored, so the marker compares
        // against the same value next time.
        ...(sos.liveUntil === null && { liveUntil: until }),
      },
    });
    if (claimed.count === 0 || !sos.member) continue;
    await sendPushNotificationToUser({
      userId: sos.member.userId,
      title: "Your SOS ends in 10 minutes",
      body: "Open ALRT to extend it by an hour or end it.",
      data: { circleId: sos.circleId, sosEventId: sos.id },
      type: PushNotificationType.familySosEndingSoon,
      urgent: true,
      // One tray entry per SOS: a later reminder replaces the earlier one.
      collapseKey: `sos-ending:${sos.id}`,
    });
    sent += 1;
  }
  return sent;
};

export const endLapsedSosEvents = async (): Promise<number> => {
  const now0 = new Date();
  const cutoff = new Date(now0.getTime() - SOS_MAX_DURATION_MS);
  const lapsed = await prisma.familySosEvent.findMany({
    where: {
      status: "active",
      OR: [
        { liveUntil: { lte: now0 } },
        { liveUntil: null, createdAt: { lte: cutoff } },
      ],
    },
    include: {
      member: { select: memberIdentitySelect },
      responses: { include: { member: { select: memberIdentitySelect } } },
    },
  });
  if (lapsed.length === 0) return 0;

  const now = new Date();
  await prisma.familySosEvent.updateMany({
    where: { id: { in: lapsed.map((sos) => sos.id) } },
    data: {
      status: "resolved",
      resolvedAt: now,
      latitude: null,
      longitude: null,
      locationLabel: null,
    },
  });

  // Wipe each trail from the moment its own SOS started.
  await Promise.all(
    lapsed.map((sos) =>
      prisma.familyLocationPing.deleteMany({
        where: sos.memberId
          ? { memberId: sos.memberId, createdAt: { gte: sos.createdAt } }
          : { sosEventId: sos.id },
      }),
    ),
  );

  // Tell the open screens (this SOS's audience only), so a receiver's map
  // stops showing a live dot.
  await Promise.allSettled(
    lapsed.map(async (sos) =>
      notifyUsers({
        userIds: await sosAudienceUserIds(sos),
        title: "SOS ended",
        // The app formats "This SOS expired at [time]" in local time from
        // resolvedAt; the push can't know the reader's time zone.
        body: "This SOS has expired.",
        data: { circleId: sos.circleId, sosEventId: sos.id, expired: true },
        type: PushNotificationType.familySosResolved,
        socketEvent: SocketEvent.familySosResolved,
        // The whole row, as a manual stand-down sends: the app's parser
        // needs memberId, and a bare {id, status} was dropped unread, which
        // left the red SOS strip live on every phone until the next reload.
        socketData: {
          ...sos,
          status: "resolved",
          resolvedAt: now,
          latitude: null,
          longitude: null,
          locationLabel: null,
        },
      }),
    ),
  );

  return lapsed.length;
};

/**
 * Stood-down SOS events for the circle, newest first, with who acknowledged
 * each one and when. This is the retained SOS history: the event log (who
 * triggered it, when it started and ended, who saw it) survives stand-down;
 * the trigger location never does. The purge job wipes coordinates an hour
 * after stand-down, but that job only runs where the scheduler is armed
 * (NODE_ENV=prod), so history strips them on the way out regardless -
 * locked rule: history keeps only time and duration, never locations.
 * Bounded so a busy circle cannot pull its entire past in one call.
 */
export const SOS_HISTORY_DAYS = 30;
export const SOS_HISTORY_LIMIT = 20;

export const getSosHistory = async (userId: string, circleId?: string) => {
  const membership = await requireMembership(userId, circleId);
  const since = new Date(Date.now() - SOS_HISTORY_DAYS * 24 * 60 * 60 * 1000);
  const events = await prisma.familySosEvent.findMany({
    where: {
      circleId: membership.circleId,
      status: { not: "active" },
      createdAt: { gte: since },
      ...sosVisibleTo(userId),
    },
    include: {
      member: { select: memberIdentitySelect },
      responses: {
        include: { member: { select: memberIdentitySelect } },
        orderBy: { createdAt: "asc" },
      },
    },
    orderBy: [{ resolvedAt: "desc" }, { createdAt: "desc" }],
    take: SOS_HISTORY_LIMIT,
  });
  return events.map((event) => ({
    ...event,
    // The sender has left or been removed: the record stays, named by the
    // name it was sent under. Same shape the app already reads.
    ...(!event.member && {
      memberId: event.memberId ?? event.endedByMemberId ?? "",
      member: {
        id: event.memberId ?? event.endedByMemberId ?? "",
        nickname: event.senderName ?? null,
        user: null,
      },
    }),
    latitude: null,
    longitude: null,
    locationLabel: null,
  }));
};

/**
 * Live SOS events the user may see. With a circleId: that circle only.
 * Without one: every circle the user belongs to, so the red strip (which
 * covers "any of your groups") survives a reload while another circle's
 * SOS is live.
 */
export const getActiveSos = async (userId: string, circleId?: string) => {
  let circleIds: string[];
  if (circleId) {
    const membership = await requireMembership(userId, circleId);
    circleIds = [membership.circleId];
  } else {
    const memberships = await prisma.familyMember.findMany({
      where: { userId },
      select: { circleId: true },
    });
    if (memberships.length === 0) {
      throw new HttpError(404, "You are not part of a family circle yet");
    }
    circleIds = memberships.map((m) => m.circleId);
  }
  const events = await prisma.familySosEvent.findMany({
    // Past its liveUntil it is over, even in the minute before the lapse
    // sweep marks it ended.
    where: {
      circleId: { in: circleIds },
      status: "active",
      AND: [sosVisibleTo(userId), sosNotLapsed()],
    },
    include: {
      member: { select: memberIdentitySelect },
      responses: {
        include: { member: { select: memberIdentitySelect } },
      },
    },
    orderBy: { createdAt: "desc" },
  });
  return events.map(withLiveUntil);
};

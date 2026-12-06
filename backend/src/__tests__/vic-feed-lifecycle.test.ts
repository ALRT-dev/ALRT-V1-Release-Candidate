import { describe, expect, it, vi } from 'vitest';
const { parseURL } = vi.hoisted(() => ({parseURL: vi.fn()}));
vi.mock('rss-parser', () => ({default: class { parseURL = parseURL; }}));
vi.mock('../services/google_map.service.js', () => ({convertAddressToLatLng:vi.fn(),convertLatLngToAddress:vi.fn()}));
vi.mock('../services/ingestion.service.js', () => ({ExternalSourceId:{viceFire:'viceFire'},getLocationsFromText:vi.fn()}));
vi.mock('../services/hazard_category.service.js', () => ({MainCategoryId:{other:'other'}}));
import { parseRSSFeedToHazards } from '../utils/ingestion.util.js';
const categories = [{id:'other',keywords:[],parent:null},{id:'bushfire',keywords:['grass'],parent:null}] as any;
const read = async (status:string, type='GRASS', idPrefix='viceFire') => {
  parseURL.mockResolvedValue({items:[{id:'1234',title:'Example incident',description:`Incident Name: Example\nType: ${type}\nLocation: Example\nStatus: ${status}`,'georss:point':'-36.7 142.2',pubDate:new Date().toISOString()}]});
  return parseRSSFeedToHazards({url:'https://example.test/rss',availableCategories:categories,idPrefix});
};
describe('Vic RSS incident resolution', () => {
  it.each([['Safe','GRASS'],['Under Control','FALSE ALARM']])('carries %s/%s through as a resolution with the original ID', async(status,type) => {
    const [active] = await read('Under Control');
    const [resolved] = await read(status,type);
    expect(resolved?.id).toBe(active?.id);
    expect(resolved?.sourceLifecycle).toBe('resolved');
    expect(new Date(resolved!.expiresAt!).getTime()).toBeLessThanOrEqual(Date.now());
  });
  it('does not mark an active incident as resolved', async() => {
    expect((await read('Under Control'))[0]?.sourceLifecycle).toBeUndefined();
  });
  it('does not apply the Victorian status rule to another source', async() => {
    expect((await read('Safe','GRASS','anotherSource'))[0]?.sourceLifecycle).toBeUndefined();
  });
});

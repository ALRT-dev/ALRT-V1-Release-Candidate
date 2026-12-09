import { GuidanceLibraryPage } from "./pages/GuidanceLibraryPage";
import { CoveragePage, GuidesPage } from "./pages/CoveragePage";
import { CountriesPage } from "./pages/CountriesPage";
import { AiUsagePage } from "./pages/AiUsagePage";
import { AssurancePage } from "./pages/AssurancePage";
import { SourceFeedsPage } from "./pages/SourceFeedsPage";
import { Navigate, Route, Routes } from "react-router-dom";
import { AuthProvider } from "./auth/AuthContext";
import { RequireAuth } from "./auth/RequireAuth";
import { ToastProvider } from "./components/ToastContext";
import { Layout } from "./components/Layout";
import { LoginPage } from "./pages/LoginPage";
import { DashboardPage } from "./pages/DashboardPage";
import { AlertsPage } from "./pages/AlertsPage";
import { HazardMapPage } from "./pages/HazardMapPage";
import { ModerationPage } from "./pages/ModerationPage";
import { SourcesPage } from "./pages/SourcesPage";
import { CategoriesPage } from "./pages/CategoriesPage";
import { UsersPage } from "./pages/UsersPage";
import { AdminAccountsPage } from "./pages/AdminAccountsPage";
import { AIPromptsPage } from "./pages/AIPromptsPage";
import { AlertTemplatesPage } from './pages/AlertTemplatesPage';
import { ConfigurationPage } from "./pages/ConfigurationPage";
import { WebhookKeysPage } from "./pages/WebhookKeysPage";
import { AskAlrtPage } from "./pages/AskAlrtPage";
import { AskAlrtLibraryPage } from "./pages/AskAlrtLibraryPage";
import { EmergencyNumbersPage } from "./pages/EmergencyNumbersPage";
import { AuditLogPage } from "./pages/AuditLogPage";
import { ChangePasswordPage } from "./pages/ChangePasswordPage";
import { SeverityLabelsPage } from "./pages/SeverityLabelsPage";

function App() {
  return (
    <AuthProvider>
      <ToastProvider>
        <Routes>
          <Route path="/login" element={<LoginPage />} />
          <Route
            path="/change-password"
            element={
              <RequireAuth>
                <ChangePasswordPage />
              </RequireAuth>
            }
          />
          <Route
            element={
              <RequireAuth>
                <Layout />
              </RequireAuth>
            }
          >
            <Route path="/" element={<DashboardPage />} />
            <Route path="/alerts" element={<AlertsPage />} />
            <Route path="/map" element={<HazardMapPage />} />
            <Route path="/moderation" element={<ModerationPage />} />
            <Route path="/sources" element={<SourcesPage />} />
            <Route path="/categories" element={<CategoriesPage />} />
            <Route path="/users" element={<UsersPage />} />
            <Route path="/admin-accounts" element={<AdminAccountsPage />} />
            <Route path="/ai-prompts" element={<AIPromptsPage />} />
            <Route path="/alert-templates" element={<AlertTemplatesPage />} />
            <Route path="/configuration" element={<ConfigurationPage />} />
            <Route path="/webhook-keys" element={<WebhookKeysPage />} />
            <Route path="/ask-alrt" element={<AskAlrtPage />} />
            <Route path="/ask-alrt-library" element={<AskAlrtLibraryPage />} />
            <Route path="/emergency-numbers" element={<EmergencyNumbersPage />} />
            <Route path="/audit-log" element={<AuditLogPage />} />
            <Route path="/severity-labels" element={<SeverityLabelsPage />} />
            <Route path="/guidance" element={<GuidanceLibraryPage />} />
            <Route path="/coverage" element={<CoveragePage />} />
            <Route path="/guides" element={<GuidesPage />} />
            <Route path="/countries" element={<CountriesPage />} />
            <Route path="/source-feeds" element={<SourceFeedsPage />} />
            <Route path="/ai-usage" element={<AiUsagePage />} />
            <Route path="/assurance" element={<AssurancePage />} />
          </Route>
          <Route path="*" element={<Navigate to="/" replace />} />
        </Routes>
      </ToastProvider>
    </AuthProvider>
  );
}

export default App;

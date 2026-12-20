import { Navigate, Route, Routes, useLocation } from 'react-router-dom'
import AdminRoute from './components/AdminRoute.jsx'
import DesignerRoute from './components/DesignerRoute.jsx'
import ManagerRoute from './components/ManagerRoute.jsx'
import ProtectedRoute from './components/ProtectedRoute.jsx'
import StudioLayout from './components/StudioLayout.jsx'
import StudioRoute from './components/StudioRoute.jsx'
import TeamRoute from './components/TeamRoute.jsx'
import { AuthProvider } from './context/AuthContext.jsx'
import { supabaseConfigured } from './supabaseClient.js'
import AboutPage from './pages/AboutPage.jsx'
import AccountPage from './pages/AccountPage.jsx'
import AdminPage from './pages/AdminPage.jsx'
import BrandingPage from './pages/BrandingPage.jsx'
import CraftPage from './pages/CraftPage.jsx'
import CreatePage from './pages/CreatePage.jsx'
import DesignerQueuePage from './pages/DesignerQueuePage.jsx'
import ExplorePage from './pages/ExplorePage.jsx'
import HomePage from './pages/HomePage.jsx'
import LibraryPage from './pages/LibraryPage.jsx'
import ManagerPage from './pages/ManagerPage.jsx'
import ManagerReviewPage from './pages/ManagerReviewPage.jsx'
import MetadataPage from './pages/MetadataPage.jsx'
import MyOrdersPage from './pages/MyOrdersPage.jsx'
import OrderDetailPage from './pages/OrderDetailPage.jsx'
import PolicyPage from './pages/PolicyPage.jsx'
import ProcessingPage from './pages/ProcessingPage.jsx'
import SignInPage from './pages/SignInPage.jsx'
import SignUpPage from './pages/SignUpPage.jsx'
import StudioOverviewPage from './pages/StudioOverviewPage.jsx'
import TeamPage from './pages/TeamPage.jsx'
import TermsPage from './pages/TermsPage.jsx'
import WelcomePage from './pages/WelcomePage.jsx'

function App() {
  const location = useLocation()
  const background = location.pathname === '/create' ? location.state?.backgroundLocation : null
  // Catches the exact failure shape from commit 08d7121 (VITE_GPU_PROXY_URL then, Supabase
  // vars now): env vars set in the local .env but never synced to Vercel's own project
  // settings. Without this check the app would otherwise crash blank at import time — see
  // supabaseClient.js.
  if (!supabaseConfigured) {
    return (
      <div style={{ padding: '3rem 1.5rem', textAlign: 'center', maxWidth: 480, margin: '0 auto' }}>
        <h1>Configuration error</h1>
        <p>
          This deployment is missing required Supabase environment variables
          (VITE_SUPABASE_URL / VITE_SUPABASE_ANON_KEY). Set them in the hosting
          provider&rsquo;s project settings and redeploy.
        </p>
      </div>
    )
  }

  return (
    <AuthProvider>
      <Routes location={background || location}>
        <Route path="/welcome" element={<WelcomePage />} />
        <Route path="/signup" element={<SignUpPage />} />
        <Route path="/signin" element={<SignInPage />} />
        <Route path="/" element={<HomePage />} />
        {/* Public — readable before signing up (linked from SignUpPage). */}
        <Route path="/policy" element={<PolicyPage />} />
        {/* Public — About/Branding/Terms, linked from AppNav's desktop sidebar + AccountPage's footer. */}
        <Route path="/about" element={<AboutPage />} />
        <Route path="/branding" element={<BrandingPage />} />
        <Route path="/terms" element={<TermsPage />} />
        <Route
          path="/library"
          element={
            <ProtectedRoute>
              <LibraryPage />
            </ProtectedRoute>
          }
        />
        <Route
          path="/account"
          element={
            <ProtectedRoute>
              <AccountPage />
            </ProtectedRoute>
          }
        />

        {/* Studio panel — persistent-sidebar shell (StudioLayout) for every staff-facing
            surface: order review, team roster, designer assignments, raw-table admin.
            StudioRoute gates entry to the whole subtree (any role with at least one
            section to see); each section is additionally gated by its own existing
            guard for defense in depth — RLS underneath both is the real boundary. */}
        <Route
          path="/studio"
          element={
            <StudioRoute>
              <StudioLayout />
            </StudioRoute>
          }
        >
          <Route index element={<StudioOverviewPage />} />
          <Route
            path="orders"
            element={
              <ManagerRoute>
                <ManagerPage />
              </ManagerRoute>
            }
          />
          <Route
            path="orders/:orderId"
            element={
              <ManagerRoute>
                <ManagerReviewPage />
              </ManagerRoute>
            }
          />
          <Route
            path="team"
            element={
              <TeamRoute>
                <TeamPage />
              </TeamRoute>
            }
          />
          <Route
            path="designer-queue"
            element={
              <DesignerRoute>
                <DesignerQueuePage />
              </DesignerRoute>
            }
          />
          <Route
            path="database"
            element={
              <AdminRoute>
                <AdminPage />
              </AdminRoute>
            }
          />
        </Route>
        {/* Retired standalone route, kept as a redirect for anyone with it bookmarked. */}
        <Route path="/admin" element={<Navigate to="/studio/database" replace />} />

        <Route
          path="/orders"
          element={
            <ProtectedRoute>
              <MyOrdersPage />
            </ProtectedRoute>
          }
        />
        <Route
          path="/orders/:orderId"
          element={
            <ProtectedRoute>
              <OrderDetailPage />
            </ProtectedRoute>
          }
        />

        {/* Guest-accessible per AGENTS.md §3 Phase 1 (browse/search doesn't require sign-in). */}
        <Route path="/explore" element={<ExplorePage />} />
        <Route
          path="/create"
          element={
            <ProtectedRoute>
              <CreatePage />
            </ProtectedRoute>
          }
        />
        <Route
          path="/processing/:jobId"
          element={
            <ProtectedRoute>
              <ProcessingPage />
            </ProtectedRoute>
          }
        />
        <Route
          path="/craft/:craftId/metadata"
          element={
            <ProtectedRoute>
              <MetadataPage />
            </ProtectedRoute>
          }
        />
        {/* Guest-accessible per AGENTS.md §3 Phase 1 (view/3D/AR doesn't require sign-in) —
            CraftPage itself already treats `user` as optional (isOwner gates Edit/Publish;
            RLS already hides anything a guest shouldn't see). Was incorrectly wrapped in
            ProtectedRoute, which bounced guests to /welcome before they could view anything. */}
        <Route path="/craft/:craftId" element={<CraftPage />} />
      </Routes>
      {background && (
        <Routes>
          <Route path="/create" element={<ProtectedRoute><CreatePage /></ProtectedRoute>} />
        </Routes>
      )}
    </AuthProvider>
  )
}

export default App

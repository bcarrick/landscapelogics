import { Toaster } from "@/components/ui/sonner";
import { TooltipProvider } from "@/components/ui/tooltip";
import NotFound from "@/pages/NotFound";
import { Route, Switch } from "wouter";
import ErrorBoundary from "./components/ErrorBoundary";
import { ThemeProvider } from "./contexts/ThemeContext";
import Home from "./pages/Home";
import AndroidBeta from "./pages/AndroidBeta";
import type { Downloads } from "./lib/downloads";

function Router({ downloads }: { downloads: Downloads | null }) {
  return (
    <Switch>
      <Route path={"/"}>
        <Home downloads={downloads} />
      </Route>
      <Route path={"/android-beta"}>
        <AndroidBeta />
      </Route>
      <Route path={"/404"} component={NotFound} />
      {/* Final fallback route */}
      <Route component={NotFound} />
    </Switch>
  );
}

function App({ downloads = null }: { downloads?: Downloads | null }) {
  return (
    <ErrorBoundary>
      <ThemeProvider defaultTheme="light" switchable>
        <TooltipProvider>
          <Toaster />
          <Router downloads={downloads} />
        </TooltipProvider>
      </ThemeProvider>
    </ErrorBoundary>
  );
}

export default App;

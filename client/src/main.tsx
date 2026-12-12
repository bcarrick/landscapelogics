import { createRoot } from "react-dom/client";
import App from "./App";
import "./index.css";
import "./theme.css";
import "./components/ProductPreview.css";
import "./components/SignatureShowcase.css";

createRoot(document.getElementById("root")!).render(<App />);

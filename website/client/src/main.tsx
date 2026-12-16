import { createRoot } from "react-dom/client";
import App from "./App";
import { parseDownloads, readInlineDownloads } from "./lib/downloads";
import "./index.css";
import "./theme.css";
import "./components/ProductPreview.css";
import "./components/SignatureShowcase.css";

const root = createRoot(document.getElementById("root")!);
// The prerendered page carries downloads.json inline. In development (or if it's missing) read the file instead.
const inline = readInlineDownloads();
root.render(<App downloads={inline} />);
if (!inline) {
  fetch("/downloads.json", { cache: "no-cache" })
    .then(response => (response.ok ? response.json() : null))
    .then(data => {
      const downloads = parseDownloads(data);
      if (downloads) root.render(<App downloads={downloads} />);
    })
    .catch(() => {});
}

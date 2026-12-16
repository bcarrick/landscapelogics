import React from "react";
import { renderToString } from "react-dom/server";
import { readFile, writeFile } from "node:fs/promises";
import path from "node:path";
import Home from "../client/src/pages/Home";
import { ThemeProvider } from "../client/src/contexts/ThemeContext";
import { parseDownloads } from "../client/src/lib/downloads";

const htmlPath = path.resolve("dist/public/index.html");
const template = await readFile(htmlPath, "utf8");
if (!template.includes('<div id="root"></div>')) {
  throw new Error(
    "The build HTML mount point was not found; refusing to publish an empty marketing page."
  );
}

// downloads.json is written by scripts/write-downloads.ts (the Publish downloads workflow runs it before the build)
// and copied into dist/public by Vite. Without it the page shows that builds are on the way.
let downloads = null;
try {
  downloads = parseDownloads(
    JSON.parse(
      await readFile(path.resolve("dist/public/downloads.json"), "utf8")
    )
  );
} catch {
  console.warn(
    "No dist/public/downloads.json; prerendering without download links."
  );
}

const render = (page: React.ReactElement) =>
  renderToString(
    <ThemeProvider defaultTheme="light" switchable>
      {page}
    </ThemeProvider>
  );
// Inlined so the browser's first render already has the links. "<" is escaped so the JSON can't end the script.
const inlineDownloads = downloads
  ? `<script id="ll-downloads" type="application/json">${JSON.stringify(downloads).replace(/</g, "\\u003c")}</script>`
  : "";

await writeFile(
  htmlPath,
  template.replace(
    '<div id="root"></div>',
    `<div id="root">${render(<Home downloads={downloads} />)}</div>${inlineDownloads}`
  )
);

await writeFile(
  path.resolve("dist/public/404.html"),
  `<!doctype html><html lang="en"><head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex"><title>Page not found — Landscape Logics</title><link rel="icon" href="/favicon.svg"><style>body{margin:0;min-height:100vh;display:grid;place-items:center;background:#f8f9f5;color:#204c36;font-family:system-ui,sans-serif}main{padding:36px;max-width:440px}small{letter-spacing:3px;color:#82976a}h1{font-size:42px;letter-spacing:-2px;line-height:1.15}p{line-height:1.8;color:#7d8a71}a{display:inline-block;margin-top:20px;background:#204c36;color:white;padding:14px 22px;border-radius:7px;text-decoration:none}</style></head><body><main><small>LANDSCAPE LOGICS / 404</small><h1>This one's a little off the path.</h1><p>We couldn't find that page. Let's get you back on track.</p><a href="/">Back to Landscape Logics</a></main></body></html>`
);
console.log(
  "Prerendered the Landscape Logics landing page and the 404 page into dist/public/."
);

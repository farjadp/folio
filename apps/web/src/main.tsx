import "./fonts.css";
import "./tokens.css";
import "./app.css";
import { createRoot } from "react-dom/client";
import { App } from "./App";
import { startSync } from "./sync";

createRoot(document.getElementById("root")!).render(<App />);
startSync();

if (import.meta.env.PROD && "serviceWorker" in navigator) void navigator.serviceWorker.register("./sw.js").catch(() => undefined);

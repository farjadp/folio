import { defineConfig } from "vitest/config";
// Each end-to-end file starts a browser and a server of its own; more than two at once choke a laptop.
export default defineConfig({ test: { testTimeout: 40_000, hookTimeout: 60_000, maxWorkers: 2 } });

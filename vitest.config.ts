import { defineConfig } from "vitest/config";

export default defineConfig({
  test: {
    include: ["tests/eval/**/*.spec.ts"],
    testTimeout: 600_000,
    hookTimeout: 30_000,
  },
});

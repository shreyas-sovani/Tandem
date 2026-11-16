import { createRequire } from "node:module";
import type { NextConfig } from "next";

const require = createRequire(import.meta.url);
const sdkSpecifierLoader = require.resolve("./loaders/sdk-specifiers.cjs");

const nextConfig: NextConfig = {
  transpilePackages: ["@tandem/sdk"],
  turbopack: {
    resolveAlias: {
      "@tandem/sdk": "./src/sdk-entry.ts",
    },
    rules: {
      "*.ts": {
        condition: {
          all: [
            { path: /(?:^|\/)packages\/sdk\/src\/.+\.ts$/ },
            { content: /from\s+["']\.[^"']+\.js["']/ },
          ],
        },
        loaders: [sdkSpecifierLoader],
        as: "*.tsx",
      },
    },
  },
};

export default nextConfig;

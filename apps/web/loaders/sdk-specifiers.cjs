"use strict";

/**
 * The SDK is TypeScript with NodeNext specifiers (`./file.js` → `./file.ts`).
 * Turbopack does not apply that mapping. Rewrite relative specifiers before
 * the file is parsed. Package imports (`viem`, `zod`, `node:fs`) are left as-is.
 *
 * @param {string | Buffer} source
 * @returns {string}
 */
function sdkSpecifiers(source) {
  const text = typeof source === "string" ? source : source.toString("utf8");
  return text.replace(/from(\s+)(["'])(\.[^"']+)\.js\2/g, "from$1$2$3.ts$2");
}

module.exports = sdkSpecifiers;

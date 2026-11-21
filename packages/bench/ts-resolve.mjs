/**
 * Node's TypeScript loader does not map a `.js` specifier onto a `.ts` source file.
 * `@tandem/sdk` is published as TypeScript with `.js` import specifiers (and enums,
 * so the bench CLI runs under `--experimental-transform-types`). Rewrite a relative
 * `.js` import to `.ts` when that source file exists; real `.js` packages fall through.
 */
import { registerHooks } from "node:module";

function isRelativeJs(specifier) {
  return (specifier.startsWith("./") || specifier.startsWith("../")) && specifier.endsWith(".js");
}

function isNotFound(error) {
  return (
    typeof error === "object" &&
    error !== null &&
    "code" in error &&
    error.code === "ERR_MODULE_NOT_FOUND"
  );
}

const sdkParent = new URL("./node_modules/@tandem/sdk/src/index.ts", import.meta.url).href;

registerHooks({
  resolve(specifier, context, nextResolve) {
    // `@tandem/bench` does not depend on viem directly. Resolve it the same way
    // `@tandem/sdk` does, so the bench CLI can use the SDK's viem install.
    if (specifier === "viem" || specifier.startsWith("viem/")) {
      return nextResolve(specifier, { ...context, parentURL: sdkParent });
    }
    if (!isRelativeJs(specifier)) return nextResolve(specifier, context);
    const tsSpecifier = `${specifier.slice(0, -3)}.ts`;
    try {
      const resolved = nextResolve(tsSpecifier, context);
      if (resolved !== null && typeof resolved === "object" && "then" in resolved) {
        return Promise.resolve(resolved).catch((error) => {
          if (!isNotFound(error)) throw error;
          return nextResolve(specifier, context);
        });
      }
      return resolved;
    } catch (error) {
      if (!isNotFound(error)) throw error;
      return nextResolve(specifier, context);
    }
  },
});

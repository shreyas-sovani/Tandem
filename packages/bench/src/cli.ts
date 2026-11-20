/**
 * Bench CLI. `health` is implemented; other commands stay unimplemented until their tasks.
 * Invoked as `pnpm bench` from the repository root.
 */
import { execute } from "./main.js";

const code = await execute(process.argv.slice(2));
process.exitCode = code;

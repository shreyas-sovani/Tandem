/**
 * Bench CLI. `health`, `setup`, and `run` are implemented.
 * Invoked as `pnpm bench` from the repository root.
 */
import { execute } from "./main.js";

const code = await execute(process.argv.slice(2));
process.exit(code);

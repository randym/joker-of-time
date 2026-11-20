/** The helper's entry: `node cli.js`, no arguments, runs the daemon (src/contract.ts is the contract). */
import { ConfigError, readConfig } from "./config";
import { startDaemon } from "./daemon";
import * as log from "./log";

function main(): void {
  if (process.argv.length > 2) {
    log.error("cli.js takes no arguments: it runs the daemon (src/contract.ts)");
    process.exit(2);
  }
  try {
    startDaemon(readConfig());
  } catch (error) {
    if (!(error instanceof ConfigError)) throw error;
    log.error(error.message);
    process.exit(2);
  }
}

main();

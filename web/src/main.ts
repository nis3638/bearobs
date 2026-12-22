import { loadConfigFromEnv } from "./config.js";
import { createAppServer } from "./server.js";

const config = loadConfigFromEnv();
const server = createAppServer(config);

server.listen(config.port, config.bindHost, () => {
  console.log(
    `[bearobs-web] listening on http://${config.bindHost}:${config.port} (noteDirs=${config.noteDirs.join(",")}, demoDir=${config.demoDir}, auth=${config.accessPassword ? "enabled" : "disabled"})`
  );
});

for (const signal of ["SIGINT", "SIGTERM"] as const) {
  process.on(signal, () => {
    server.close(() => {
      process.exit(0);
    });
  });
}

import {
  createWebServer,
  DEFAULT_HOST,
  DEFAULT_PORT,
  DEFAULT_WEB_ROOT,
} from "./static-server.mjs";

function parsePort(raw) {
  if (raw === undefined || raw === "") {
    return DEFAULT_PORT;
  }
  if (!/^\d+$/.test(String(raw).trim())) {
    throw new RangeError(`Invalid PORT environment variable: ${raw}`);
  }
  const num = Number(raw);
  if (!Number.isInteger(num) || num < 0 || num > 65535) {
    throw new RangeError(`PORT out of range [0, 65535]: ${raw}`);
  }
  return num;
}

const port = parsePort(process.env.PORT);
const srv = createWebServer({
  rootDir: DEFAULT_WEB_ROOT,
  host: DEFAULT_HOST,
  port,
});

const bound = await srv.listen(port);
console.log(`MoonS2 Studio running at ${bound.url}`);

let shuttingDown = false;
function shutdown() {
  if (shuttingDown) return;
  shuttingDown = true;
  void bound.close().finally(() => {
    process.exit(0);
  });
}

process.on("SIGINT", shutdown);
process.on("SIGTERM", shutdown);

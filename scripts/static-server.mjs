import http from "node:http";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));

export const DEFAULT_HOST = "127.0.0.1";
export const DEFAULT_PORT = 4174;
export const DEFAULT_WEB_ROOT = path.resolve(__dirname, "..", "web");

export const MIME_TYPES = Object.freeze({
  ".html": "text/html; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".wasm": "application/wasm",
  ".svg": "image/svg+xml",
  ".json": "application/json; charset=utf-8",
  ".geojson": "application/geo+json; charset=utf-8",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".jpeg": "image/jpeg",
  ".ico": "image/x-icon",
  ".txt": "text/plain; charset=utf-8",
  ".webmanifest": "application/manifest+json; charset=utf-8",
});

function isWithinRoot(realRoot, targetPath) {
  const rel = path.relative(realRoot, targetPath);
  if (!rel) return false;
  if (rel === ".." || rel.startsWith(`..${path.sep}`) || path.isAbsolute(rel)) {
    return false;
  }
  return true;
}

function sendPlain(res, statusCode, message, extraHeaders = {}, isHead = false) {
  if (res.headersSent || res.writableEnded) return;
  const body = Buffer.from(message, "utf8");
  res.writeHead(statusCode, {
    "Content-Type": "text/plain; charset=utf-8",
    "Content-Length": String(body.length),
    "Cache-Control": "no-store",
    ...extraHeaders,
  });
  if (isHead) {
    res.end();
  } else {
    res.end(body);
  }
}

function resolveCanonicalRoot(rootDir) {
  const realRoot = fs.realpathSync(path.resolve(rootDir));
  const stat = fs.statSync(realRoot);
  if (!stat.isDirectory()) {
    throw new Error(`Static server root is not a directory: ${realRoot}`);
  }
  return realRoot;
}

function validatePort(port) {
  if (typeof port === "string") {
    if (!/^\d+$/.test(port.trim())) {
      throw new RangeError(`Invalid TCP port: ${port}`);
    }
  } else if (typeof port !== "number") {
    throw new RangeError(`Invalid TCP port: ${port}`);
  }
  const num = Number(port);
  if (!Number.isInteger(num) || num < 0 || num > 65535) {
    throw new RangeError(`Invalid TCP port: ${port}`);
  }
  return num;
}

/**
 * Creates a symlink-safe, malformed-URL-safe static HTTP request handler
 * bound strictly to `rootDir` (canonicalized via `fs.realpathSync`).
 */
export function createStaticHandler(rootDir = DEFAULT_WEB_ROOT, options = {}) {
  const realRoot = resolveCanonicalRoot(rootDir);
  const beforeRequest =
    typeof options.beforeRequest === "function" ? options.beforeRequest : null;

  return async function handleStaticRequest(req, res) {
    let fh = null;
    try {
      if (beforeRequest) {
        const handled = await beforeRequest(req, res);
        if (handled || res.headersSent || res.writableEnded) {
          return;
        }
      }

      const method = (req.method || "GET").toUpperCase();
      const isHead = method === "HEAD";
      if (method !== "GET" && !isHead) {
        sendPlain(res, 405, "Method Not Allowed", { Allow: "GET, HEAD" }, false);
        return;
      }

      const rawUrl = typeof req.url === "string" ? req.url : "/";
      const rawPath = rawUrl.split("?")[0];
      if (rawPath.includes("\0") || /%00/i.test(rawPath)) {
        sendPlain(res, 400, "Bad Request", {}, isHead);
        return;
      }

      let decodedPath;
      try {
        decodedPath = decodeURIComponent(rawPath);
      } catch {
        sendPlain(res, 400, "Bad Request", {}, isHead);
        return;
      }

      if (decodedPath.includes("\0") || decodedPath.includes("\\")) {
        sendPlain(res, 400, "Bad Request", {}, isHead);
        return;
      }

      const stripped = decodedPath.replace(/^\/+/, "");
      const rel = stripped.length === 0 ? "index.html" : stripped;
      const lexicalCandidate = path.resolve(realRoot, rel);
      if (!isWithinRoot(realRoot, lexicalCandidate)) {
        sendPlain(res, 403, "Forbidden", {}, isHead);
        return;
      }

      let realCandidate;
      try {
        realCandidate = await fs.promises.realpath(lexicalCandidate);
      } catch (err) {
        const code = err && err.code;
        if (code === "ENOENT" || code === "ENOTDIR") {
          sendPlain(res, 404, "Not Found", {}, isHead);
        } else if (code === "EINVAL" || code === "ENAMETOOLONG") {
          sendPlain(res, 400, "Bad Request", {}, isHead);
        } else {
          sendPlain(res, 403, "Forbidden", {}, isHead);
        }
        return;
      }

      if (!isWithinRoot(realRoot, realCandidate)) {
        sendPlain(res, 403, "Forbidden", {}, isHead);
        return;
      }

      try {
        fh = await fs.promises.open(realCandidate, "r");
      } catch (err) {
        const code = err && err.code;
        if (code === "ENOENT" || code === "ENOTDIR") {
          sendPlain(res, 404, "Not Found", {}, isHead);
        } else if (code === "EISDIR") {
          sendPlain(res, 403, "Forbidden", {}, isHead);
        } else {
          sendPlain(res, 403, "Forbidden", {}, isHead);
        }
        return;
      }

      const stat = await fh.stat();
      if (!stat.isFile()) {
        sendPlain(res, 403, "Forbidden", {}, isHead);
        return;
      }

      const ext = path.extname(realCandidate).toLowerCase();
      const headers = {
        "Content-Type": MIME_TYPES[ext] || "application/octet-stream",
        "Content-Length": String(stat.size),
        "Cache-Control": "no-store",
        "X-Content-Type-Options": "nosniff",
      };

      if (isHead) {
        res.writeHead(200, headers);
        res.end();
        return;
      }

      const data = await fh.readFile();
      headers["Content-Length"] = String(data.length);
      res.writeHead(200, headers);
      res.end(data);
    } catch {
      sendPlain(res, 500, "Internal Server Error", {}, (req.method || "").toUpperCase() === "HEAD");
    } finally {
      if (fh) {
        await fh.close().catch(() => {});
      }
    }
  };
}

/**
 * Creates a hardened static web server (unbound until `listen()` is called).
 *
 * @param {object} [options]
 * @param {string} [options.rootDir] - Static root directory (defaults to `web/`).
 * @param {string} [options.host="127.0.0.1"] - Bind host.
 * @param {number} [options.port=4174] - Preferred TCP port (`0` for ephemeral).
 * @param {Function|null} [options.beforeRequest=null] - Optional async hook `(req, res) => boolean`.
 */
export function createWebServer({
  rootDir = DEFAULT_WEB_ROOT,
  host = DEFAULT_HOST,
  port = DEFAULT_PORT,
  beforeRequest = null,
} = {}) {
  const realRoot = resolveCanonicalRoot(rootDir);
  const validatedPort = validatePort(port);
  const handler = createStaticHandler(realRoot, { beforeRequest });
  const server = http.createServer((req, res) => {
    void handler(req, res);
  });

  function close() {
    return new Promise((resolve, reject) => {
      if (!server.listening) {
        resolve();
        return;
      }
      server.close((err) => {
        if (err) reject(err);
        else resolve();
      });
    });
  }

  function listen(overridePort = validatedPort) {
    const targetPort = validatePort(overridePort);
    return new Promise((resolve, reject) => {
      const onError = (err) => {
        server.off("listening", onListening);
        reject(err);
      };
      const onListening = () => {
        server.off("error", onError);
        const addr = server.address();
        const boundPort =
          addr && typeof addr === "object" ? addr.port : targetPort;
        const url = `http://${host}:${boundPort}/`;
        resolve({
          server,
          rootDir: realRoot,
          host,
          port: boundPort,
          url,
          close,
        });
      };
      server.once("error", onError);
      server.once("listening", onListening);
      server.listen(targetPort, host);
    });
  }

  return {
    server,
    rootDir: realRoot,
    host,
    port: validatedPort,
    listen,
    close,
  };
}

/**
 * Creates and immediately binds a static web server (defaults to ephemeral port `0`).
 */
export async function startWebServer({
  rootDir = DEFAULT_WEB_ROOT,
  host = DEFAULT_HOST,
  port = 0,
  beforeRequest = null,
} = {}) {
  const srv = createWebServer({ rootDir, host, port, beforeRequest });
  return srv.listen(port);
}

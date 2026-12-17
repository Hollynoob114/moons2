// MoonBit's JS backend prints the same binary64 values with different
// precision and exponent widths on Windows and Unix. Keep the existing
// Windows spelling, with an exact round-trip check for every replacement.
import { readFileSync, writeFileSync } from "node:fs";
import { pathToFileURL } from "node:url";

function normalizeNumber(raw) {
  const value = Number(raw);
  let [mantissa, exponent] = raw.split("e");
  if (mantissa.replace(".", "").replace(/^0+/, "").length >= 17) {
    const formatted = exponent === undefined ? value.toPrecision(17) : value.toExponential(16);
    [mantissa, exponent] = formatted.split("e");
    if (mantissa.includes(".")) mantissa = mantissa.replace(/0+$/, "").replace(/\.$/, "");
  }
  const out = exponent === undefined
    ? mantissa
    : mantissa + "e" + exponent[0] + exponent.slice(1).padStart(3, "0");
  if (!Number.isFinite(value) || !Object.is(value, Number(out))) {
    throw new Error("JS literal failed binary64 round trip: " + raw);
  }
  return out;
}

// Match only the pinned compiler's output grammar. Consume quoted strings,
// flat templates and comments as opaque tokens. Its only other slash is
// spaced division. Fail on unfamiliar syntax instead of editing through it.
const token = /\/\/[^\r\n\u2028\u2029]*|\/\*[\s\S]*?\*\/|"(?:\\[\s\S]|[^"\\])*"|'(?:\\[\s\S]|[^'\\])*'|`(?:\\[\s\S]|[^`\\])*`|(?<![\p{ID_Continue}$.\u200c\u200d])(?:\d+\.\d+(?:e[+-]\d+)?|\d+e[+-]\d+)(?![\p{ID_Continue}$.\u200c\u200d])|["'`\/\\]/gu;

export function normalizeBridge(source) {
  return source.replace(token, (text, offset) => {
    if (/^\d/.test(text)) return normalizeNumber(text);
    if (text.startsWith("`") && text.replace(/\$\{[^{}]*\}/g, "").includes("${")) {
      throw new Error("Unsupported nested template in compiled bridge");
    }
    if (text.length > 1) return text;
    if (text === "/" && /[\w$)\]] /.test(source.slice(offset - 2, offset)) &&
        source[offset + 1] === " " && !/\b(?:return|throw|yield|case) $/.test(source.slice(offset - 9, offset))) {
      return text;
    }
    throw new Error("Unsupported compiled bridge syntax at offset " + offset);
  });
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [input, output] = process.argv.slice(2);
  const body = readFileSync(input, "utf8");
  writeFileSync(output, normalizeBridge(body), "utf8");
}

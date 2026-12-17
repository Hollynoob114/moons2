// Shared theme, language, and navigation preference synchronization across MoonS2 pages.
// Keeps GitHub Pages relative paths (./home.html, ./, ./index-lab.html, ./benchmarks.html) clean.

export const VALID_SHEETS = ["observatory", "cyanotype", "parchment"];

function updateUrlParam(key, val) {
  try {
    const url = new URL(location.href);
    url.searchParams.set(key, val);
    history.replaceState(null, "", `${url.pathname}${url.search}${url.hash}`);
  } catch {
    // ignore under file:// or restricted history
  }
}

export function readInitialLang() {
  const params = new URLSearchParams(location.search);
  const q = params.get("lang");
  if (q === "zh" || q === "en") return q;
  try {
    const saved = localStorage.getItem("moons2.lang");
    if (saved === "zh" || saved === "en") return saved;
  } catch {
    // ignore
  }
  return (navigator.language || "").toLowerCase().startsWith("zh") ? "zh" : "en";
}

export function readInitialSheet() {
  const params = new URLSearchParams(location.search);
  const q = params.get("sheet");
  if (VALID_SHEETS.includes(q)) return q;
  try {
    const saved = localStorage.getItem("moons2.sheet");
    if (VALID_SHEETS.includes(saved)) return saved;
  } catch {
    // ignore
  }
  return "observatory";
}

export function persistLang(lang) {
  const norm = lang === "zh" ? "zh" : "en";
  document.documentElement.lang = norm === "zh" ? "zh-CN" : "en";
  try {
    localStorage.setItem("moons2.lang", norm);
  } catch {
    // ignore
  }
  updateUrlParam("lang", norm);
  return norm;
}

export function persistSheet(sheet) {
  if (!VALID_SHEETS.includes(sheet)) return "observatory";
  document.documentElement.dataset.sheet = sheet;
  try {
    localStorage.setItem("moons2.sheet", sheet);
  } catch {
    // ignore
  }
  updateUrlParam("sheet", sheet);
  return sheet;
}

export function syncNavLinks(lang, sheet) {
  const links = document.querySelectorAll("a[data-nav-preserve]");
  for (const a of links) {
    const baseHref = a.getAttribute("data-base-href") || a.getAttribute("href");
    if (!a.getAttribute("data-base-href")) {
      a.setAttribute("data-base-href", baseHref);
    }
    const [pathAndQuery, hash = ""] = baseHref.split("#");
    const [pathname, existingQuery = ""] = pathAndQuery.split("?");
    const params = new URLSearchParams(existingQuery);
    params.set("lang", lang);
    params.set("sheet", sheet);
    const qs = params.toString();
    a.setAttribute("href", `${pathname}${qs ? `?${qs}` : ""}${hash ? `#${hash}` : ""}`);
  }
}

export function bindSheetButtons(onChange) {
  const btns = Array.from(document.querySelectorAll("[data-sheet-btn]"));
  const apply = (sheet, persist = true) => {
    const s = persist ? persistSheet(sheet) : (document.documentElement.dataset.sheet = sheet);
    for (const b of btns) {
      b.setAttribute("aria-pressed", b.dataset.sheetBtn === s ? "true" : "false");
    }
    if (onChange) onChange(s);
  };
  for (const b of btns) {
    b.addEventListener("click", () => apply(b.dataset.sheetBtn, true));
  }
  return apply;
}

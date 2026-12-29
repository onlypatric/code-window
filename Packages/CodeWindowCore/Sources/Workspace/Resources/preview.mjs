// Builds one React component for the preview panel, or reads its props.
//
//   node preview.mjs build|props '{"project":…,"file":…,"out":…,"esbuild":…}'
//
// Prints one line of JSON. Nothing is written into the project.
import { createRequire } from "node:module";
import fs from "node:fs";
import path from "node:path";

const [command, raw] = process.argv.slice(2);
const options = JSON.parse(raw);
const { project, file } = options;

/** The nearest folder with a package.json, so a monorepo's packages work. */
function packageRoot(from) {
  let folder = path.dirname(from);
  while (folder.startsWith(project)) {
    if (fs.existsSync(path.join(folder, "package.json"))) return folder;
    folder = path.dirname(folder);
  }
  return project;
}
const root = packageRoot(file);
const hidden = !options.export && options.local ? "__preview_" + options.local : null;
const own = createRequire(path.join(root, "package.json"));
const tryResolve = (name) => { try { return own.resolve(name); } catch { return null; } };
// A pipe takes a long answer in pieces, so leaving has to wait for the last.
const print = (value) => new Promise((done) => process.stdout.write(JSON.stringify(value) + "\n", done));

// ---------------------------------------------------------------- Props

function readProps() {
  const where = tryResolve("typescript");
  if (!where) return { components: {}, note: "Controls need TypeScript in the project. Props can still be typed as JSON." };
  const ts = own(where);
  if (!ts.createProgram) return { components: {}, note: "This TypeScript version can't list props. Props can still be typed as JSON." };

  let compiler = { jsx: ts.JsxEmit.ReactJSX, allowJs: true, esModuleInterop: true };
  const config = ts.findConfigFile(path.dirname(file), ts.sys.fileExists);
  if (config) {
    const read = ts.readConfigFile(config, ts.sys.readFile);
    compiler = { ...ts.parseJsonConfigFileContent(read.config, ts.sys, path.dirname(config), undefined, config).options, allowJs: true };
  }
  const program = ts.createProgram([file], { ...compiler, noEmit: true, skipLibCheck: true });
  const checker = program.getTypeChecker();
  const source = program.getSourceFile(file);
  const module = source && checker.getSymbolAtLocation(source);
  const components = {};
  if (!source) return { components };
  const exported = module ? checker.getExportsOfModule(module).map((s) => [s.name, s]) : [];
  if (hidden) {
    const local = checker.getSymbolsInScope(source, ts.SymbolFlags.Value).find((s) => s.name === options.local);
    if (local) exported.push([hidden, local]);
  }

  const isOwn = (symbol) => (symbol.declarations ?? []).some((d) => !d.getSourceFile().fileName.includes("/node_modules/"));

  function describe(type, symbol) {
    const written = symbol.valueDeclaration?.type?.getText() ?? "";
    if (/ReactNode|ReactElement|JSX\.Element/.test(written)) return { kind: "node" };
    const parts = (type.isUnion() ? type.types : [type]).filter((t) => !(t.flags & (ts.TypeFlags.Undefined | ts.TypeFlags.Null)));
    if (parts.every((t) => t.flags & ts.TypeFlags.BooleanLike)) return { kind: "boolean" };
    if (parts.every((t) => t.isStringLiteral() || t.isNumberLiteral())) return { kind: "choice", choices: parts.map((t) => t.value) };
    // `"a" | "b" | (string & {})` still offers the named ones.
    const literals = parts.filter((t) => t.isStringLiteral());
    if (literals.length > 1) return { kind: "choice", choices: literals.map((t) => t.value) };
    if (parts.every((t) => t.flags & ts.TypeFlags.StringLike)) return { kind: "string" };
    if (parts.every((t) => t.flags & ts.TypeFlags.NumberLike)) return { kind: "number" };
    if (parts.length === 1 && parts[0].getCallSignatures().length) return { kind: "function" };
    return { kind: "json" };
  }

  /** A value of the type, so a required prop doesn't start out missing. */
  function sample(type, name, depth = 0) {
    const t = type.isUnion() ? type.types.find((x) => !(x.flags & (ts.TypeFlags.Undefined | ts.TypeFlags.Null))) ?? type : type;
    if (t.isStringLiteral() || t.isNumberLiteral()) return t.value;
    if (t.flags & ts.TypeFlags.StringLike) return /src|url|href|image|avatar/i.test(name) ? "#" : name;
    if (t.flags & ts.TypeFlags.NumberLike) return 1;
    if (t.flags & ts.TypeFlags.BooleanLike) return false;
    if (checker.isArrayType(t)) {
      const item = checker.getTypeArguments(t)[0];
      return depth < 3 && item ? [sample(item, name, depth + 1), sample(item, name, depth + 1)] : [];
    }
    if (t.getCallSignatures().length) return null;
    if (t.symbol?.name === "Date") return new Date(0).toISOString();
    const value = {};
    if (depth < 3) for (const p of t.getProperties()) {
      if (p.flags & ts.SymbolFlags.Optional) continue;
      value[p.name] = sample(checker.getTypeOfSymbolAtLocation(p, source), p.name, depth + 1);
    }
    return value;
  }

  for (let [name, symbol] of exported) {
    if (symbol.flags & ts.SymbolFlags.Alias) symbol = checker.getAliasedSymbol(symbol);
    const signature = checker.getTypeOfSymbolAtLocation(symbol, source).getCallSignatures()[0];
    if (!signature) continue;
    const parameter = signature.getParameters()[0];
    const props = [];
    if (parameter) {
      const type = checker.getTypeOfSymbolAtLocation(parameter, source);
      for (const property of type.getProperties()) {
        // The hundreds of HTML attributes would hide the component's own.
        if (!isOwn(property) && property.name !== "children") continue;
        // The router's own, which a page preview fills in.
        if (options.page && (property.name === "params" || property.name === "searchParams")) continue;
        const propertyType = checker.getTypeOfSymbolAtLocation(property, source);
        const optional = !!(property.flags & ts.SymbolFlags.Optional);
        const prop = { name: property.name, optional, type: checker.typeToString(propertyType), ...describe(propertyType, property) };
        if (property.name === "children") prop.kind = "node";
        if (prop.kind === "node") { if (!optional) prop.value = "Content"; }
        else if (!optional && prop.kind !== "function") prop.value = sample(propertyType, property.name);
        // The app keeps values as JSON text.
        if (prop.value !== undefined) prop.value = JSON.stringify(prop.value);
        props.push(prop);
      }
    }
    components[name] = props;
  }
  return { components };
}

// ---------------------------------------------------------------- Bundle

// Stand-ins for the parts of Next.js that only work inside its server.
const next = {
  "next/link": `const React = require("react");
    module.exports = { __esModule: true, default: React.forwardRef(({ href, prefetch, replace, scroll, ...rest }, ref) =>
      React.createElement("a", { ...rest, ref, href: typeof href === "string" ? href : href?.pathname ?? "#",
        onClick: (e) => { e.preventDefault(); rest.onClick?.(e); window.__preview.log("navigate " + JSON.stringify(href)); } })) };`,
  "next/image": `const React = require("react");
    module.exports = { __esModule: true, default: React.forwardRef(({ src, priority, fill, loader, quality, placeholder, blurDataURL, unoptimized, style, ...rest }, ref) =>
      React.createElement("img", { ...rest, ref, src: typeof src === "string" ? src : src?.default ?? src?.src,
        style: fill ? { position: "absolute", inset: 0, width: "100%", height: "100%", ...style } : style })) };`,
  "next/navigation": `const log = (what) => (to) => window.__preview.log(what + " " + (to ?? ""));
    const router = { push: log("push"), replace: log("replace"), back: log("back"), forward: log("forward"), refresh: log("refresh"), prefetch() {} };
    module.exports = { useRouter: () => router, usePathname: () => "/", useSearchParams: () => new URLSearchParams(),
      useParams: () => ({}), useSelectedLayoutSegment: () => null, useSelectedLayoutSegments: () => [],
      redirect: log("redirect"), notFound: log("notFound") };`,
  "next/router": `const router = { pathname: "/", query: {}, asPath: "/", push: (to) => window.__preview.log("push " + to), replace() {}, back() {} };
    module.exports = { __esModule: true, useRouter: () => router, default: router };`,
  "next/head": `module.exports = { __esModule: true, default: () => null };`,
  "next/script": `module.exports = { __esModule: true, default: () => null };`,
  "next/dynamic": `const React = require("react");
    module.exports = { __esModule: true, default: (load) => { const Lazy = React.lazy(() => load().then((m) => m.default ? m : { default: m }));
      return (props) => React.createElement(React.Suspense, { fallback: null }, React.createElement(Lazy, props)); } };`,
  "next/font": `const font = () => ({ className: "", variable: "", style: {} });
    module.exports = new Proxy({}, { get: (_, key) => key === "__esModule" ? true : font });`,
  "server-only": ``,
  "next/headers": `const none = { get: () => undefined, getAll: () => [], has: () => false, set() {}, delete() {} };
    module.exports = { cookies: async () => none, headers: async () => new Headers(), draftMode: async () => ({ isEnabled: false }) };`,
  "next/cache": `const nothing = () => {};
    module.exports = { revalidatePath: nothing, revalidateTag: nothing, unstable_noStore: nothing, unstable_cacheTag: nothing,
      unstable_cacheLife: nothing, cacheTag: nothing, cacheLife: nothing, unstable_cache: (f) => f };`,
};

const runtime = `
import * as React from "react";
import { createRoot } from "react-dom/client";
const send = (message) => window.webkit?.messageHandlers?.preview?.postMessage(message);
window.__preview = {
  log: (text) => send({ log: String(text) }),
  fail: (text) => send({ error: String(text) }),
};
for (const level of ["log", "warn", "error"]) {
  const original = console[level];
  console[level] = (...values) => {
    // React writes its messages with placeholders.
    let rest = values;
    if (typeof values[0] === "string" && values[0].includes("%")) {
      let used = 1;
      rest = [values[0].replace(/%[sodifOc]/g, (p) => p === "%c" ? (used++, "") : String(values[used++] ?? "")), ...values.slice(used)];
    }
    send({ log: (level === "log" ? "" : level + ": ") + rest.map((v) => { try { return typeof v === "string" ? v : JSON.stringify(v); } catch { return String(v); } }).join(" ").slice(0, 2000) });
    original(...values);
  };
}
addEventListener("error", (e) => window.__preview.fail(e.message));
addEventListener("unhandledrejection", (e) => window.__preview.fail(e.reason?.message ?? e.reason));

class Boundary extends React.Component {
  state = { error: null };
  static getDerivedStateFromError(error) { return { error }; }
  componentDidCatch(error) { window.__preview.fail(error?.message ?? error); }
  render() {
    return this.state.error
      ? React.createElement("pre", { style: { color: "#d33", whiteSpace: "pre-wrap", font: "12px ui-monospace" } }, String(this.state.error?.stack ?? this.state.error))
      : this.props.children;
  }
}

/** Layouts return the whole document, which can't be nested in a page. */
function unwrap(element) {
  if (Array.isArray(element)) return element.map(unwrap);
  if (!React.isValidElement(element)) return element;
  if (element.type === "head") return null;
  if (element.type !== "html" && element.type !== "body") return element;
  const { children, className, style } = element.props;
  return React.createElement("div", { key: element.key ?? element.type, className, style }, React.Children.map(children, unwrap));
}

export function start(module, { page, layouts, params }) {
  const isComponent = (v) => typeof v === "function" || (v && typeof v === "object" && "$$typeof" in v);
  const names = Object.keys(module).filter((n) => (n === "default" || /^[A-Z]/.test(n)) && isComponent(module[n]));
  const root = createRoot(document.getElementById("root"));
  let version = 0;
  // Functions are replaced by ones that say they were called.
  // A server component is a function to wait for. It works as long as it
  // needs nothing that only the server has. The ones it renders are too.
  const isAsync = (f) => f?.constructor?.name === "AsyncFunction";
  const settle = async (node) => {
    if (Array.isArray(node)) return Promise.all(node.map(settle));
    if (!React.isValidElement(node)) return node;
    if (isAsync(node.type)) return React.createElement(React.Fragment, { key: node.key }, await settle(await node.type(node.props)));
    const children = node.props.children;
    if (children === undefined || typeof children === "function") return node;
    const settled = await settle(children);
    return Array.isArray(children) ? React.cloneElement(node, undefined, ...settled) : React.cloneElement(node, undefined, settled);
  };
  const element = async (name, props, functions) => {
    const Component = module[name] ?? module[names[0]];
    if (!Component) return null;
    const all = { ...props };
    for (const f of functions ?? []) all[f] = (...args) => window.__preview.log(f + "(" + args.map((a) => a?.nativeEvent ? "event" : JSON.stringify(a)).join(", ") + ")");
    if (page) { all.params ??= Promise.resolve(params); all.searchParams ??= Promise.resolve({}); }
      let node = isAsync(Component) ? await settle(await Component(all)) : React.createElement(Component, all);
      for (const layout of [...layouts].reverse()) {
        try {
          const wrapped = await layout({ children: node, params: Promise.resolve(params) });
          node = unwrap(await settle(wrapped));
        } catch (error) {
          window.__preview.log("A layout was left out: " + (error?.message ?? error));
        }
      }
    return React.createElement(Boundary, null, React.createElement(React.Suspense, { fallback: null }, node));
  };
  const show = async (make) => {
    const turn = ++version;
    try {
      const node = await make();
      if (turn === version) root.render(React.createElement(React.Fragment, { key: turn }, node));
    } catch (error) {
      window.__preview.fail(error?.message ?? error);
    }
  };
  window.__preview.render = (name, props, functions) => show(() => element(name, props, functions));
  // Several sets of values beside each other.
  window.__preview.compare = (name, sets, functions) => show(async () => React.createElement("div",
    { style: { display: "flex", flexWrap: "wrap", gap: 16, alignItems: "flex-start", justifyContent: "center" } },
    ...await Promise.all(sets.map(async ([label, props], i) => React.createElement("figure",
      { key: i, style: { margin: 0, padding: 12, border: "1px dashed rgb(128 128 128 / .4)", borderRadius: 8, position: "relative" } },
      React.createElement("figcaption", { style: { font: "11px -apple-system", opacity: .6, marginBottom: 8 } }, label),
      await element(name, props, functions))))));
  send({ components: names });
}
`;

/** The layouts around an app router page, outermost first. */
function layouts() {
  if (!options.page) return [];
  const found = [];
  let folder = path.dirname(file);
  while (folder.startsWith(root) && folder !== root) {
    const layout = ["layout.tsx", "layout.jsx", "layout.js"].map((n) => path.join(folder, n)).find((n) => fs.existsSync(n));
    if (layout && layout !== file) found.unshift(layout);
    if (path.basename(folder) === "app") return found;
    folder = path.dirname(folder);
  }
  return [];
}

/** Made-up values for the folders named `[like-this]`. */
function routeParams() {
  const values = {};
  for (const [, rest, name] of file.matchAll(/\[(\.\.\.)?([\w-]+)\]/g)) values[name] = rest ? [name] : name;
  return values;
}

/** The stylesheet every page of the app has, where Tailwind and fonts are set up. */
function globalStyles() {
  if (options.styles) return [options.styles];
  const names = ["app/globals.css", "src/app/globals.css", "app/global.css", "src/app/global.css", "styles/globals.css",
    "src/styles/globals.css", "src/index.css", "src/globals.css", "src/styles.css", "src/App.css"];
  return names.map((n) => path.join(root, n)).filter((n) => fs.existsSync(n)).slice(0, 1);
}

/** The project's own PostCSS setup, which is how Tailwind runs. */
async function postcss() {
  const config = ["postcss.config.mjs", "postcss.config.js", "postcss.config.cjs"].map((n) => path.join(root, n)).find((n) => fs.existsSync(n));
  if (!config || !tryResolve("postcss")) return null;
  const loaded = (await import(config)).default;
  const load = (name, settings) => { const plugin = own(name); return (plugin.default ?? plugin)(settings); };
  const plugins = Array.isArray(loaded.plugins)
    ? loaded.plugins.map((p) => Array.isArray(p) ? load(...p) : typeof p === "string" ? load(p, {}) : p)
    : Object.entries(loaded.plugins ?? {}).filter(([, s]) => s !== false).map(([name, settings]) => load(name, settings));
  return own("postcss")(plugins);
}

/** Only the settings that are meant to reach the browser. */
function publicEnvironment() {
  const values = { NODE_ENV: "development" };
  for (const name of [".env", ".env.development", ".env.local", ".env.development.local"]) {
    let text;
    try { text = fs.readFileSync(path.join(root, name), "utf8"); } catch { continue; }
    for (const match of text.matchAll(/^\s*(NEXT_PUBLIC_\w+|VITE_\w+|REACT_APP_\w+)\s*=\s*(.*?)\s*$/gm))
      values[match[1]] = match[2].replace(/^(["'])(.*)\1$/, "$2");
  }
  return values;
}

async function build() {
  const esbuild = createRequire(import.meta.url)(options.esbuild);
  if (!tryResolve("react-dom/client")) return { errors: [{ text: "React isn't installed in this project. Run npm install." }] };
  const styles = globalStyles();
  const processor = await postcss();
  process.chdir(root);

  const plugin = {
    name: "preview",
    setup(build) {
      build.onResolve({ filter: /^(next\/(link|image|navigation|router|head|headers|cache|script|dynamic|font\/\w+)|server-only|client-only)$/ }, (a) =>
        ({ path: a.path.startsWith("next/font/") ? "next/font" : a.path, namespace: "stub" }));
      build.onLoad({ filter: /.*/, namespace: "stub" }, (a) => ({ contents: next[a.path] ?? "", loader: "js", resolveDir: root }));
      build.onResolve({ filter: /^(node:.+|(fs|path|crypto|os|child_process|net|tls|zlib|http|https|stream)(\/.*)?)$/ }, (a) =>
        a.path.startsWith("node:") || !tryResolve(a.path + "/package.json") ? { path: a.path, namespace: "empty" } : null);
      build.onLoad({ filter: /.*/, namespace: "empty" }, () => ({ contents: "module.exports = {};", loader: "js" }));
      build.onResolve({ filter: /^preview:runtime$/ }, () => ({ path: "runtime", namespace: "runtime" }));
      build.onLoad({ filter: /.*/, namespace: "runtime" }, () => ({ contents: runtime, loader: "js", resolveDir: root }));
      // Files in `public` are asked for by path when the page runs.
      build.onResolve({ filter: /^\// }, (a) => a.kind === "url-token" ? { path: a.path, external: true } : null);
      if (hidden) build.onLoad({ filter: /\.(tsx|jsx)$/ }, async (a) => a.path !== file ? null : {
        contents: await fs.promises.readFile(a.path, "utf8") + `\nexport { ${options.local} as ${hidden} };\n`,
        loader: a.path.endsWith(".tsx") ? "tsx" : "jsx", resolveDir: path.dirname(a.path),
      });
      if (processor) build.onLoad({ filter: /\.css$/ }, async (a) => {
        if (a.path.includes("/node_modules/")) return null;
        const result = await processor.process(await fs.promises.readFile(a.path, "utf8"), { from: a.path, map: false });
        return { contents: result.css, loader: a.path.endsWith(".module.css") ? "local-css" : "css", resolveDir: path.dirname(a.path) };
      });
    },
  };

  const around = layouts();
  const entry = [
    ...styles.map((s) => `import ${JSON.stringify(s)};`),
    `import { start } from "preview:runtime";`,
    `import * as module from ${JSON.stringify(file)};`,
    ...around.map((layout, i) => `import Layout${i} from ${JSON.stringify(layout)};`),
    `start(module, { page: ${!!options.page}, layouts: [${around.map((_, i) => "Layout" + i)}], params: ${JSON.stringify(routeParams())} });`,
  ].join("\n");

  fs.mkdirSync(options.out, { recursive: true });
  const asset = [".png", ".jpg", ".jpeg", ".gif", ".webp", ".avif", ".svg", ".woff", ".woff2", ".ttf", ".mp4"];
  try {
    const result = await esbuild.build({
      stdin: { contents: entry, resolveDir: root, loader: "js", sourcefile: "preview-entry.js" },
      outfile: path.join(options.out, "bundle.js"),
      bundle: true, format: "iife", jsx: "automatic", banner: { js: "window.process ??= { env: {}, cwd: () => '/' };" }, sourcemap: "inline", logLevel: "silent", metafile: true,
      plugins: [plugin],
      absWorkingDir: root,
      loader: { ".js": "jsx", ".module.css": "local-css", ...Object.fromEntries(asset.map((e) => [e, "dataurl"])) },
      define: { "process.env": JSON.stringify(publicEnvironment()), "import.meta.env": JSON.stringify(publicEnvironment()) },
      nodePaths: [path.join(root, "node_modules")],
    });
    fs.writeFileSync(path.join(options.out, "index.html"), `<!doctype html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<style>body{margin:0;font-family:-apple-system,system-ui,sans-serif}
${options.page ? "#root{min-height:100vh}" : "body{display:flex;min-height:100vh;align-items:center;justify-content:center;background-image:radial-gradient(rgb(128 128 128/.25) 1px,transparent 1px);background-size:16px 16px}#root{padding:24px;max-width:100%;box-sizing:border-box}"}</style>
${fs.existsSync(path.join(options.out, "bundle.css")) ? '<link rel="stylesheet" href="bundle.css">' : ""}
</head><body><div id="root"></div><script src="bundle.js"></script></body></html>`);
    // So the panel knows which changes matter.
    const inputs = Object.keys(result.metafile.inputs).filter((n) => !n.includes("node_modules") && !n.includes(":")).map((n) => path.resolve(root, n));
    return { errors: [], inputs, public: path.join(root, "public"), styles: styles[0] ?? null };
  } catch (error) {
    const errors = (error.errors ?? [{ text: error.message }]).slice(0, 20).map((e) => ({
      text: e.text, file: e.location ? path.resolve(root, e.location.file) : null, line: e.location?.line ?? null,
    }));
    return { errors };
  }
}

/** The class names the project's Tailwind knows, and its colors. */
async function tailwind() {
  let resolved = tryResolve("@tailwindcss/node");
  if (!resolved) {
    for (const through of ["@tailwindcss/postcss", "@tailwindcss/vite", "@tailwindcss/cli"]) {
      const from = tryResolve(through);
      try { if (from) { resolved = createRequire(from).resolve("@tailwindcss/node"); break; } } catch {}
    }
  }
  if (!resolved) return { classes: [], colors: {} };
  const { __unstable__loadDesignSystem } = createRequire(import.meta.url)(resolved);
  const sheet = globalStyles()[0];
  const css = sheet ? fs.readFileSync(sheet, "utf8") : '@import "tailwindcss";';
  const system = await __unstable__loadDesignSystem(css, { base: sheet ? path.dirname(sheet) : root });
  const colors = {};
  for (const [name, entry] of system.theme.entries())
    if (name.startsWith("--color-")) colors[name.slice(8)] = entry.value;
  return { classes: system.getClassList().map(([name]) => name), colors };
}

try {
  await print(command === "classes" ? await tailwind() : command === "props" ? readProps() : await build());
} catch (error) {
  await print(command === "classes" ? { classes: [], colors: {} }
    : command === "props" ? { components: {}, note: error.message } : { errors: [{ text: error.message }] });
}
// esbuild and Tailwind can keep the process alive.
process.exit(0);

// The brand kit's rules (brand/brand.schema.json), in plain JS with no
// dependencies, so apply.mjs, CI and anything else that bundles it check a
// kit the same way. Returns the problems, in words; an empty list is a good
// kit. Unknown keys are problems too: a kit carries what the schema names and
// nothing else.

export const APPS = ["manager", "kitchen", "coordinator", "driver"];

const NAME = /^[A-Za-z0-9 &'.-]{1,30}$/;
const PACKAGE = /^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$/;
const HEX = /^#[0-9A-Fa-f]{6}$/;
const REPO = /^[A-Za-z0-9-]{1,39}\/[A-Za-z0-9._-]{1,100}$/;

const isObject = (value) => value !== null && typeof value === "object" && !Array.isArray(value);

function onlyKeys(object, allowed, where, problems) {
  for (const key of Object.keys(object)) {
    if (!allowed.includes(key)) problems.push(`${where}: "${key}" is not part of a brand kit`);
  }
}

export function validateKit(kit) {
  const problems = [];
  if (!isObject(kit)) return ["The brand kit is not an object."];
  onlyKeys(kit, ["version", "brand", "apps", "colors", "updates"], "kit", problems);
  if (kit.version !== 1) problems.push("version must be 1");

  if (!isObject(kit.brand)) problems.push("brand is missing");
  else {
    onlyKeys(kit.brand, ["name"], "brand", problems);
    if (typeof kit.brand.name !== "string" || !NAME.test(kit.brand.name)) {
      problems.push("brand.name: 1 to 30 letters, digits, spaces and & ' . -");
    }
  }

  if (!isObject(kit.apps)) problems.push("apps is missing");
  else {
    onlyKeys(kit.apps, APPS, "apps", problems);
    const ids = new Map();
    let enabled = 0;
    for (const name of APPS) {
      const app = kit.apps[name];
      if (!isObject(app)) {
        problems.push(`apps.${name} is missing`);
        continue;
      }
      onlyKeys(app, ["enabled", "name", "applicationId"], `apps.${name}`, problems);
      if (typeof app.enabled !== "boolean") problems.push(`apps.${name}.enabled must be true or false`);
      if (app.enabled === true) enabled++;
      if (typeof app.name !== "string" || !NAME.test(app.name)) {
        problems.push(`apps.${name}.name: 1 to 30 letters, digits, spaces and & ' . -`);
      }
      const id = app.applicationId;
      if (typeof id !== "string" || id.length > 100 || !PACKAGE.test(id)) {
        problems.push(`apps.${name}.applicationId: a package name such as com.example.${name}`);
      } else if (id === "za.co.onln" || id.startsWith("za.co.onln.")) {
        problems.push(`apps.${name}.applicationId: za.co.onln is Upskale's own; use the brand's`);
      } else if (ids.has(id)) {
        problems.push(`apps.${name}.applicationId: the same as apps.${ids.get(id)}'s; each app needs its own`);
      } else ids.set(id, name);
    }
    if (enabled === 0) problems.push("apps: switch at least one app on");
  }

  if (!isObject(kit.colors)) problems.push("colors is missing");
  else {
    onlyKeys(kit.colors, ["primary", "iconBackground"], "colors", problems);
    if (typeof kit.colors.primary !== "string" || !HEX.test(kit.colors.primary)) {
      problems.push("colors.primary: a colour such as #E5484D");
    }
    if (kit.colors.iconBackground !== undefined && (typeof kit.colors.iconBackground !== "string" || !HEX.test(kit.colors.iconBackground))) {
      problems.push("colors.iconBackground: a colour such as #FFFFFF");
    }
  }

  if (kit.updates !== "play") {
    if (!isObject(kit.updates)) problems.push('updates: "play", or { "github": "owner/repo" }');
    else {
      onlyKeys(kit.updates, ["github"], "updates", problems);
      if (typeof kit.updates.github !== "string" || !REPO.test(kit.updates.github)) {
        problems.push("updates.github: owner/repo");
      }
    }
  }
  return problems;
}

/**
 * The icon's problems: a PNG, 1024 by 1024, 8-bit, nothing after its end.
 * A raster on purpose: an SVG can carry script and links to elsewhere.
 */
export function validateIcon(png) {
  const signature = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  if (!Buffer.isBuffer(png) || png.length < 33 || !png.subarray(0, 8).equals(signature)) return ["The icon is not a PNG."];
  if (png.length > 4 * 1024 * 1024) return ["The icon is over 4 MB."];
  if (png.toString("ascii", 12, 16) !== "IHDR") return ["The icon is not a PNG."];
  const width = png.readUInt32BE(16);
  const height = png.readUInt32BE(20);
  const problems = [];
  if (width !== 1024 || height !== 1024) problems.push(`The icon is ${width}x${height}; it must be 1024x1024.`);
  if (png[24] !== 8) problems.push("The icon must be an 8-bit PNG.");
  // Walk the chunks to IEND: anything after it is not part of the picture.
  let offset = 8;
  let ended = false;
  while (offset + 8 <= png.length) {
    const length = png.readUInt32BE(offset);
    const type = png.toString("ascii", offset + 4, offset + 8);
    offset += 12 + length;
    if (type === "IEND") {
      ended = true;
      break;
    }
  }
  if (!ended || offset !== png.length) problems.push("The icon has data after the end of the picture.");
  return problems;
}

/** The kit as `--dart-define-from-file` values (lib/core/brand.dart). */
export function dartDefines(kit) {
  const argb = (hex) => String(parseInt(`FF${hex.slice(1)}`, 16));
  return {
    BRAND_CUSTOM: "true",
    BRAND_NAME: kit.brand.name,
    BRAND_APP_MANAGER: kit.apps.manager.name,
    BRAND_APP_KITCHEN: kit.apps.kitchen.name,
    BRAND_APP_COORDINATOR: kit.apps.coordinator.name,
    BRAND_APP_DRIVER: kit.apps.driver.name,
    BRAND_PRIMARY: argb(kit.colors.primary),
    BRAND_UPDATES_GITHUB: kit.updates === "play" ? "" : kit.updates.github,
    ...(kit.updates === "play" ? { UPSKALE_STORE: "play" } : {}),
  };
}

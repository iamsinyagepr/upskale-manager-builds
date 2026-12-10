// Turns a brand kit into what a custom build needs, without touching a
// committed file:
//
//   node tool/brand/apply.mjs <brand.json> <icon.png>
//
// writes, under build/brand/:
//   brand.json                    the checked kit, for Gradle (BRAND_FILE)
//   defines.json                  for flutter build --dart-define-from-file
//   res/<app>/...                 launcher icons, which Gradle lays over the
//                                 app's own (its <app>Release and <app>Debug
//                                 source sets, see android/app/build.gradle.kts)
//   listing/<app>/playstore-icon.png   the 512px Play listing icon
//
// The kit and the icon are checked first (kit.mjs), and nothing from either
// reaches a command line: the icon is drawn into an SVG as a data URL and the
// SVG rendered by the Tauri CLI's `icon` command, as Upskale's own icons are
// (upskaleapp/scripts/generate-manager-icons.mjs). Every path written is
// inside build/brand.
import { spawnSync } from "node:child_process";
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { APPS, dartDefines, validateIcon, validateKit } from "./kit.mjs";

const root = resolve(import.meta.dirname, "../..");
const [kitPath, iconPath] = process.argv.slice(2);
if (!kitPath || !iconPath) {
  console.error("usage: node tool/brand/apply.mjs <brand.json> <icon.png>");
  process.exit(2);
}

let kit;
try {
  kit = JSON.parse(readFileSync(kitPath, "utf8"));
} catch (error) {
  console.error(`The brand kit is not JSON: ${error.message}`);
  process.exit(1);
}
const icon = readFileSync(iconPath);
const problems = [...validateKit(kit), ...validateIcon(icon)];
if (problems.length) {
  console.error(`The brand kit can't be built:\n  ${problems.join("\n  ")}`);
  process.exit(1);
}

const out = join(root, "build/brand");
rmSync(out, { recursive: true, force: true });
mkdirSync(out, { recursive: true });
writeFileSync(join(out, "brand.json"), `${JSON.stringify(kit, null, 2)}\n`);
writeFileSync(join(out, "defines.json"), `${JSON.stringify(dartDefines(kit), null, 2)}\n`);

// --- Icons -----------------------------------------------------------------------------------

const background = kit.colors.iconBackground ?? "#FFFFFF";
const logo = `data:image/png;base64,${icon.toString("base64")}`;

// Each app but the manager carries a badge, as Upskale's do, so a counter
// with several installed can tell them apart: a disc in the brand's colour
// with the job's symbol (Material icons: SoupKitchen, HeadsetMic,
// DeliveryDining) in whichever of black and white reads on it.
const GLYPHS = {
  kitchen: "M6.4 7c-.34.55-.4.97-.4 1.38C6 9.15 7 11 7 12c0 .95-.4 1.5-.4 1.5H5.1s.4-.55.4-1.5c0-1-1-2.85-1-3.62 0-.41.06-.83.4-1.38zm5 0c-.34.55-.4.97-.4 1.38 0 .77 1 2.62 1 3.62 0 .95-.4 1.5-.4 1.5h1.5s.4-.55.4-1.5c0-1-1-2.85-1-3.62 0-.41.06-.83.4-1.38zM8.15 7c-.34.55-.4.97-.4 1.38 0 .77 1 2.63 1 3.62 0 .95-.4 1.5-.4 1.5h1.5s.4-.55.4-1.5c0-1-1-2.85-1-3.62 0-.41.06-.83.4-1.38zm13.32-.5s.13-1.06.13-1.5c0-1.65-1.35-3-3-3-1.54 0-2.81 1.16-2.98 2.65L14.53 15H4.01c-.6 0-1.09.53-1 1.13C3.53 19.46 6.39 22 9.75 22c3.48 0 6.34-2.73 6.71-6.23L17.61 4.9c.05-.51.47-.9.99-.9.55 0 1 .45 1 1 0 .3-.1 1.25-.1 1.25z",
  coordinator: "M12 1a9 9 0 0 0-9 9v7c0 1.66 1.34 3 3 3h3v-8H5v-2c0-3.87 3.13-7 7-7s7 3.13 7 7v2h-4v8h4v1h-7v2h6c1.66 0 3-1.34 3-3V10a9 9 0 0 0-9-9",
  driver: "M19 7c0-1.1-.9-2-2-2h-3v2h3v2.65L13.52 14H10V9H6c-2.21 0-4 1.79-4 4v3h2c0 1.66 1.34 3 3 3s3-1.34 3-3h4.48L19 10.35zM7 17c-.55 0-1-.45-1-1h2c0 .55-.45 1-1 1 M5 6h5v2H5zM19 13c-1.66 0-3 1.34-3 3s1.34 3 3 3 3-1.34 3-3-1.34-3-3-3m0 4c-.55 0-1-.45-1-1s.45-1 1-1 1 .45 1 1-.45 1-1 1",
};

/** Black or white, whichever contrasts more with `hex` (AppColors.inkOn). */
function inkOn(hex) {
  const channel = (i) => {
    const c = parseInt(hex.slice(1 + i * 2, 3 + i * 2), 16) / 255;
    return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  };
  const l = 0.2126 * channel(0) + 0.7152 * channel(1) + 0.0722 * channel(2);
  return 1.05 / (l + 0.05) >= (l + 0.05) / 0.05 ? "#FFFFFF" : "#000000";
}

const SIZE = 1024;
const doc = (body) => `<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 ${SIZE} ${SIZE}">${body}</svg>\n`;
const picture = (width) => {
  const at = (SIZE - width) / 2;
  return `<image x="${at}" y="${at}" width="${width}" height="${width}" preserveAspectRatio="xMidYMid meet" href="${logo}" xlink:href="${logo}"/>`;
};
function badge(app, c, r) {
  const glyph = GLYPHS[app];
  if (!glyph) return "";
  const g = r * 1.15;
  const fill = kit.colors.primary;
  return `<circle cx="${c}" cy="${c}" r="${r + Math.round(r * 0.16)}" fill="${background}"/>` +
    `<circle cx="${c}" cy="${c}" r="${r}" fill="${fill}"/>` +
    `<svg x="${c - g / 2}" y="${c - g / 2}" width="${g}" height="${g}" viewBox="0 0 24 24"><path d="${glyph}" fill="${inkOn(fill)}"/></svg>`;
}
// The brand's picture fills most of a tile, and for an adaptive icon stays in
// the middle 61% (the 66dp safe circle of 108dp), as launchers crop the rest.
const variants = (app) => ({
  tile: doc(`<rect width="${SIZE}" height="${SIZE}" rx="228" fill="${background}"/>${picture(820)}${badge(app, 760, 180)}`),
  round: doc(`<clipPath id="c"><circle cx="512" cy="512" r="512"/></clipPath><g clip-path="url(#c)"><rect width="${SIZE}" height="${SIZE}" fill="${background}"/>${picture(760)}</g>${badge(app, 740, 165)}`),
  foreground: doc(`${picture(Math.round(SIZE * 0.61))}${badge(app, 650, 112)}`),
});

const work = mkdtempSync(join(tmpdir(), "brand-icons-"));
function render(name, svg, sizes) {
  const source = join(work, `${name}.svg`);
  writeFileSync(source, svg);
  const dir = join(work, name);
  const unique = [...new Set(sizes)].sort((a, b) => a - b);
  // npx is a .cmd on Windows, which only runs through a shell. Every part of
  // this line is a path this script made or a number.
  const command = ["npx", "--yes", "@tauri-apps/cli@2", "icon", JSON.stringify(source), "-o", JSON.stringify(dir), "-p", unique.join(",")].join(" ");
  const run = spawnSync(command, { cwd: work, stdio: "inherit", shell: true });
  if (run.status !== 0) throw new Error(`Drawing the ${name} icon failed.`);
  return (size) => join(dir, `${size}x${size}.png`);
}

const DENSITIES = { ldpi: 0.75, mdpi: 1, hdpi: 1.5, xhdpi: 2, xxhdpi: 3, xxxhdpi: 4 };
const px = (dp, scale) => Math.round(dp * scale);
// No monochrome layer: a brand's picture is not a one-colour mark, and
// Android draws the full-colour icon when there is none.
const adaptive = `<?xml version="1.0" encoding="utf-8"?>
<!-- Generated by tool/brand/apply.mjs from the brand kit. -->
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
  <background android:drawable="@color/ic_launcher_background"/>
  <foreground android:drawable="@mipmap/ic_launcher_foreground"/>
</adaptive-icon>
`;

try {
  for (const app of APPS) {
    if (!kit.apps[app].enabled) continue;
    const svgs = variants(app);
    const tile = render(`${app}-tile`, svgs.tile, [...Object.values(DENSITIES).map((s) => px(48, s)), 512]);
    const round = render(`${app}-round`, svgs.round, Object.values(DENSITIES).map((s) => px(48, s)));
    const foreground = render(`${app}-foreground`, svgs.foreground, Object.values(DENSITIES).map((s) => px(108, s)));
    const res = join(out, "res", app);
    for (const [density, scale] of Object.entries(DENSITIES)) {
      const dir = join(res, `mipmap-${density}`);
      mkdirSync(dir, { recursive: true });
      copyFileSync(tile(px(48, scale)), join(dir, "ic_launcher.png"));
      copyFileSync(round(px(48, scale)), join(dir, "ic_launcher_round.png"));
      copyFileSync(foreground(px(108, scale)), join(dir, "ic_launcher_foreground.png"));
    }
    mkdirSync(join(res, "mipmap-anydpi-v26"), { recursive: true });
    writeFileSync(join(res, "mipmap-anydpi-v26/ic_launcher.xml"), adaptive);
    writeFileSync(join(res, "mipmap-anydpi-v26/ic_launcher_round.xml"), adaptive);
    mkdirSync(join(res, "values"), { recursive: true });
    writeFileSync(
      join(res, "values/ic_launcher_background.xml"),
      `<?xml version="1.0" encoding="utf-8"?>\n<resources>\n  <color name="ic_launcher_background">${background.toUpperCase()}</color>\n</resources>\n`,
    );
    const listing = join(out, "listing", app);
    mkdirSync(listing, { recursive: true });
    copyFileSync(tile(512), join(listing, "playstore-icon.png"));
    console.log(`${app}: ${kit.apps[app].name} (${kit.apps[app].applicationId})`);
  }
} finally {
  rmSync(work, { recursive: true, force: true });
}
console.log(`Brand kit applied: ${out}`);

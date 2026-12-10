// Builds a business's own apps from its brand kit: its names, package names,
// icon and colour, signed with its key. The same script runs on a person's
// computer (Tillset runs it) and in the brand's own GitHub workflow, on
// Windows, macOS and Linux.
//
//   node tool/brand/build.mjs <brand.json> <icon.png> <aab|apk> [apps...]
//
// The apps default to every one the kit switches on. Output goes to
// release/brand/<version>/: <app>.aab or <app>.apk, and for an APK its
// <app>.json (version_code, version_name, sha256, size, notes), which is what
// the app's self-updater reads from the brand's GitHub release. Each app's
// 512px Play listing icon goes beside it.
//
// From the environment, never from the kit:
//   KEYSTORE_PATH, KEYSTORE_PASSWORD, KEY_ALIAS, KEY_PASSWORD   the brand's key
//   GOOGLE_SERVICES_JSON_PATH   optional: the brand's Firebase project, for push
//   MAPS_API_KEY                optional: its Android Maps key
//   RELEASE_NOTES               optional: the notes for <app>.json
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { copyFileSync, existsSync, mkdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { APPS } from "./kit.mjs";

const root = resolve(import.meta.dirname, "../..");
process.chdir(root);

const [kitPath, iconPath, kind, ...asked] = process.argv.slice(2);
const fail = (message, code = 2) => {
  console.error(message);
  process.exit(code);
};
if (!kitPath || !iconPath || !kind) fail("usage: node tool/brand/build.mjs <brand.json> <icon.png> <aab|apk> [apps...]");
if (kind !== "aab" && kind !== "apk") fail("kind must be aab or apk");
for (const name of ["KEYSTORE_PATH", "KEYSTORE_PASSWORD", "KEY_ALIAS", "KEY_PASSWORD"]) {
  if (!process.env[name]) fail(`${name} is not set: a custom build is signed with the brand's own key.`);
}
for (const app of asked) if (!APPS.includes(app)) fail(`unknown app: ${app}`);

/**
 * Runs a command with its output passed through. Flutter is a .bat on
 * Windows, which only runs through a shell, so there each argument is
 * quoted; every one is a fixed word, a checked app name or a path this
 * script made.
 */
function run(command, args, env = process.env) {
  const windows = process.platform === "win32";
  const quote = (arg) => (/^[\w@%+=:,./-]+$/.test(arg) ? arg : `"${arg.replace(/"/g, '\\"')}"`);
  const result = windows
    ? spawnSync([command, ...args].map(quote).join(" "), { stdio: "inherit", shell: true, env })
    : spawnSync(command, args, { stdio: "inherit", env });
  if (result.status !== 0) fail(`${command} ${args[0] ?? ""} failed.`, result.status || 1);
}

run(process.execPath, ["tool/brand/apply.mjs", kitPath, iconPath]);
const brandFile = join(root, "build/brand/brand.json");
const kit = JSON.parse(readFileSync(brandFile, "utf8"));
const defines = JSON.parse(readFileSync(join(root, "build/brand/defines.json"), "utf8"));
const apps = asked.length ? asked : APPS.filter((app) => kit.apps[app].enabled);
for (const app of apps) if (!kit.apps[app].enabled) fail(`${app} is switched off in the brand kit.`);

const env = { ...process.env, BRAND_FILE: brandFile };
// A Play build leaves the self-updater out, as Upskale's do.
const play = kind === "aab" || defines.UPSKALE_STORE === "play";
if (play) env.UPSKALE_STORE = "play";
else delete env.UPSKALE_STORE;

// The brand's Firebase file goes where the google-services plugin looks for
// each app, and away again afterwards: it belongs to this build only.
const placed = [];
const cleanup = () => {
  for (const file of placed) rmSync(file, { force: true });
};
process.on("exit", cleanup);
if (process.env.GOOGLE_SERVICES_JSON_PATH) {
  for (const app of apps) {
    const dir = join(root, `android/app/src/${app}Release`);
    mkdirSync(dir, { recursive: true });
    const file = join(dir, "google-services.json");
    copyFileSync(process.env.GOOGLE_SERVICES_JSON_PATH, file);
    placed.push(file);
  }
}

const version = readFileSync("pubspec.yaml", "utf8").match(/^version:\s*(\S+)/m)?.[1];
if (!version || !/^\d+\.\d+\.\d+\+\d+$/.test(version)) fail("pubspec.yaml's version isn't x.y.z+code.");
const [versionName, versionCode] = version.split("+");
const out = join(root, "release/brand", version);
mkdirSync(out, { recursive: true });

const maps = process.env.MAPS_API_KEY ? [`-PMAPS_API_KEY=${process.env.MAPS_API_KEY}`] : [];
for (const app of apps) {
  console.log(`==> ${kit.apps[app].name} (${app}) ${version}, ${kind}`);
  const common = ["--release", "--flavor", app, "--dart-define-from-file=build/brand/defines.json"];
  if (kind === "aab") {
    run("flutter", ["build", "appbundle", ...common, "--dart-define=UPSKALE_STORE=play", ...maps], env);
    copyFileSync(`build/app/outputs/bundle/${app}Release/app-${app}-release.aab`, join(out, `${app}.aab`));
    const mapping = `build/app/outputs/mapping/${app}Release/mapping.txt`;
    if (existsSync(mapping)) copyFileSync(mapping, join(out, `${app}-mapping.txt`));
  } else {
    run("flutter", ["build", "apk", ...common, ...(play ? ["--dart-define=UPSKALE_STORE=play"] : []), ...maps], env);
    const apk = join(out, `${app}.apk`);
    copyFileSync(`build/app/outputs/flutter-apk/app-${app}-release.apk`, apk);
    const bytes = readFileSync(apk);
    writeFileSync(
      join(out, `${app}.json`),
      `${JSON.stringify(
        {
          version_code: Number(versionCode),
          version_name: versionName,
          sha256: createHash("sha256").update(bytes).digest("hex"),
          size: statSync(apk).size,
          notes: process.env.RELEASE_NOTES ?? "",
        },
        null,
        2,
      )}\n`,
    );
  }
  copyFileSync(join(root, `build/brand/listing/${app}/playstore-icon.png`), join(out, `${app}-playstore-icon.png`));
}
console.log(`Built into ${out}`);

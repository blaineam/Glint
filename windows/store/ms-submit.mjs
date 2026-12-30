#!/usr/bin/env node
// Glint's Microsoft Store draft, built through Microsoft's `msstore` command-line tool: category, the
// nine listings with their screenshots, and the package. It never commits: pressing Submit (or
// `msstore submission publish 9P1FWJFH6063`) is a separate step.
//
//   msstore must be configured (msstore reconfigure …). Start from a draft made by the API: one
//   made in Partner Center can't be changed by the tool. `msstore publish <bundle> -id <id> --noCommit`
//   makes one (it stops at a prompt it can't show without a terminal; that's fine).
//
//   node windows/store/ms-submit.mjs <Glint-x.y.z.msixbundle> [--dry-run]
import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const APP = process.env.STORE_APP_ID || '9P1FWJFH6063';
const here = fileURLToPath(new URL('.', import.meta.url));
const [bundle] = process.argv.slice(2).filter((a) => !a.startsWith('--'));
const dryRun = process.argv.includes('--dry-run');
if (!bundle || !statSync(bundle).isFile()) throw new Error('use: ms-submit.mjs <bundle.msixbundle> [--dry-run]');

// Listing language → the Store API's language code.
const API = { 'en-us': 'en-us', 'de-de': 'de', 'es-es': 'es', 'fr-fr': 'fr', 'it-it': 'it', 'ja-jp': 'ja', 'ko-kr': 'ko', 'pt-br': 'pt-br', 'zh-hans': 'zh-cn' };
const NOTES = `Glint is a free, open-source utility that lives in the notification area and sends DDC/CI commands to external monitors so the keyboard's brightness and volume keys control them. It is a desktop (full trust) app because it registers the volume keys as global hotkeys, reads brightness keys through raw input (the media-key page only) and talks to monitors through the display driver and WMI as the signed-in user: no administrator rights, no drivers and no background service are needed. Launch at login is a StartupTask that starts disabled. Glint makes no network connections. There is no account, no ads and no analytics. Source: https://github.com/blaineam/Glint`;

const ms = (args) => {
  const r = spawnSync('msstore', args, { encoding: 'utf8', maxBuffer: 512 * 1024 * 1024 });
  if (r.status !== 0) {
    // The tool hides the service's reason unless asked for verbose output.
    const verbose = spawnSync('msstore', [...args, '-v'], { encoding: 'utf8', maxBuffer: 512 * 1024 * 1024 });
    const lines = `${verbose.stdout}\n${verbose.stderr}`.split('\n');
    const at = lines.findIndex((l) => /fail:/.test(l));
    const why = at < 0 ? '' : lines.slice(at, at + 12).join('\n');
    throw new Error(`msstore ${args[0]} ${args[1] ?? ''} failed (${r.status})\n${(r.stdout || '').slice(-1500)}\n${why}`);
  }
  return r.stdout;
};
const draft = () => { const t = ms(['submission', 'get', APP]); return JSON.parse(t.slice(t.indexOf('{'))); };

// Everything local first: the PNGs the Store wants (JPEG in the repository) and the zip to upload.
const work = mkdtempSync(join(tmpdir(), 'glint-ms-'));
const stage = join(work, 'zip');
mkdirSync(stage);
copyFileSync(bundle, join(stage, basename(bundle)));
const listings = {};
for (const [language, code] of Object.entries(API)) {
  const text = JSON.parse(readFileSync(join(here, 'listings', `${language}.json`), 'utf8'));
  const headlines = JSON.parse(readFileSync(join(here, 'headlines.json'), 'utf8'))[language];
  const images = [];
  for (const file of readdirSync(join(here, 'shots', language)).filter((f) => f.endsWith('.jpg')).sort()) {
    const name = `${code}-${file.replace(/\.jpg$/, '.png')}`;
    const r = spawnSync('sips', ['-s', 'format', 'png', join(here, 'shots', language, file), '--out', join(stage, name)], { encoding: 'utf8' });
    if (r.status !== 0) throw new Error(`sips failed for ${file}`);
    images.push({ FileName: name, FileStatus: 'PendingUpload', ImageType: 'Screenshot', Description: headlines[file.replace(/\.jpg$/, '')] });
  }
  listings[code] = {
    BaseListing: {
      Title: text.title, ShortDescription: text.short, Description: text.description,
      Keywords: text.terms, Features: text.features, Images: images,
    },
  };
}
const zip = join(work, 'package.zip');
const z = spawnSync('zip', ['-q', '-r', zip, '.'], { cwd: stage, encoding: 'utf8' });
if (z.status !== 0) throw new Error(`zip failed: ${z.stderr}`);
console.log(`ready: ${Object.keys(listings).length} languages, ${(statSync(zip).size / 1e6).toFixed(1)} MB to upload`);
if (dryRun) process.exit(0);

const sub = draft();
if (!sub.FileUploadUrl) throw new Error('this draft has no upload address: it was made in Partner Center. Delete it and make one with `msstore publish --noCommit`.');
sub.ApplicationCategory = 'UtilitiesAndTools';
sub.Listings = listings;
sub.NotesForCertification = NOTES;
// Windows desktop only (the package's TargetDeviceFamily is Windows.Desktop); the service wants all four set.
sub.AllowTargetFutureDeviceFamilies = { Desktop: true, Mobile: false, Xbox: false, Holographic: false };
sub.AllowMicrosoftDecideAppAvailabilityToFutureDeviceFamilies = false;
sub.ApplicationPackages = [{ FileName: basename(bundle), FileStatus: 'PendingUpload', MinimumDirectXVersion: 'None', MinimumSystemRam: 'None' }];
ms(['submission', 'update', APP, JSON.stringify(sub)]);
console.log('draft updated');

// The zip goes to the draft's blob address (a short-lived signed URL: never printed).
const response = await fetch(sub.FileUploadUrl, { method: 'PUT', headers: { 'x-ms-blob-type': 'BlockBlob' }, body: readFileSync(zip) });
if (!response.ok) throw new Error(`upload failed: ${response.status} ${await response.text().then((t) => t.slice(0, 300))}`);
console.log('uploaded; not committed');
const after = draft();
console.log('packages:', JSON.stringify((after.ApplicationPackages || []).map((p) => [p.FileName, p.FileStatus])));
console.log('languages:', Object.keys(after.Listings || {}).join(', '));

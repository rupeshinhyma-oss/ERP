#!/usr/bin/env node
/**
 * Regenerates lib/features/shell/nav_registry.g.dart from the three web sidebars, so the
 * mobile menus always match the web.  Run from the Mobile_App folder (it sits beside the ERPs):
 *
 *   cd tool && npm install esbuild && cd .. && node tool/gen_nav.js
 */
const path = require('path');
const fs = require('fs');
const os = require('os');
const { buildSync } = require(require.resolve('esbuild', { paths: [path.join(__dirname), process.cwd()] }));

const ROOT = path.resolve(__dirname, '..', '..'); // the ERP folder containing ERP_Main, Inhyma_ERP, Yinglima_ERP
function load(erp) {
  const src = path.join(ROOT, erp, 'frontend', 'src');
  const out = path.join(os.tmpdir(), `nav_${erp}.cjs`);
  buildSync({ entryPoints: [path.join(src, 'lib', 'nav.ts')], bundle: true, format: 'cjs', platform: 'node', outfile: out, alias: { '@': src }, logLevel: 'error' });
  delete require.cache[out];
  return require(out);
}
const q = (s) => JSON.stringify(s ?? '').replace(/\$/g, '\\$');
function item(i) {
  const perms = i.anyPermissions ? `anyPermissions: [${i.anyPermissions.map(q).join(', ')}], ` : '';
  const perm = i.permission ? `permission: ${q(i.permission)}, ` : '';
  const sa = i.superAdminOnly ? 'superAdminOnly: true, ' : '';
  const asp = i.allowActiveSalesperson ? `allowActiveSalesperson: ${q(i.allowActiveSalesperson)}, ` : '';
  const kids = i.children ? `children: [\n${i.children.map((c) => '          ' + item(c)).join(',\n')},\n        ], ` : '';
  return `NavItem(key: ${q(i.key)}, label: ${q(i.label)}, path: ${q(i.path || '')}, icon: ${q(i.icon || '')}, ${perm}${perms}${sa}${asp}${kids})`;
}
const sections = (name, arr) =>
  `const List<NavSection> ${name} = [\n` +
  arr.map((s) => `  NavSection(label: ${q(s.label)}, items: [\n${s.items.map((i) => '    ' + item(i)).join(',\n')},\n  ]),`).join('\n') +
  '\n];\n';

const inh = load('Inhyma_ERP').NAV_SECTIONS;
const yin = load('Yinglima_ERP').NAV_SECTIONS;
const main = load('ERP_Main');
const cp = JSON.parse(JSON.stringify(main.NAV_SECTIONS));
for (const s of cp) for (const i of s.items) if (i.key === 'users') i.children = main.ACCESS_SECTION_TABS;

const header = `// GENERATED from the web apps' src/lib/nav.ts (Inhyma_ERP, Yinglima_ERP, ERP_Main) -- do not edit by hand.
// Regenerate with tool/gen_nav.js whenever a web sidebar changes, so mobile menus stay identical to the web.
// ignore_for_file: lines_longer_than_80_chars
import 'nav_models.dart';

`;
const target = path.join(__dirname, '..', 'lib', 'features', 'shell', 'nav_registry.g.dart');
fs.writeFileSync(target, header + sections('inhymaNav', inh) + '\n' + sections('yinglimaNav', yin) + '\n' + sections('controlPlaneNav', cp));
console.log('Wrote', target);

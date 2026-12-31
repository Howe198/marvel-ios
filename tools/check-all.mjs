/* 统一自检入口（M9）。
 *
 * 用法：
 *   node tools/check-all.mjs          只跑 offline（默认，CI 用）
 *   node tools/check-all.mjs --all    连 optional 一起跑（需要外网 / 仓库外数据）
 *   node tools/check-all.mjs --strict optional 失败也让进程非 0
 *
 * offline：只读仓库文件、假域名、不联网，任何一项失败都返回非 0。
 * optional：依赖外网或仓库外小程序源码，失败只提示，不影响 offline 结论。
 */
import { spawnSync } from 'node:child_process';
import path from 'node:path';

const root = process.cwd();
const args = new Set(process.argv.slice(2));
const runOptional = args.has('--all');
const strict = args.has('--strict');

const OFFLINE = [
  'check-drpy',
  'check-tvbox',
  'check-vod-sources-fix',
  'check-subscription-delete',
  'check-danmaku',
  'check-ipad',
  'check-vod',
  'check-vod-import',
  'check-vod-subscription',
  'check-vod-grid',
  'check-vod-tab',
  'check-vod-channel',
  'check-continue-watching',
  'check-update-alert',
  'check-what-to-watch',
  'check-storage',
  'check-a11y',
  'check-uitest-seed',
  'check-dynamic-type',
  'check-keyboard',
  'check-rating-format',
  'check-player-full',
  'check-player-orientation',
  'check-dlna',
  'check-p25-audit',
  'check-shared-catalog',
  'check-shared-tvbox',
];

const OPTIONAL = [
  'check-archive',
  'check-mine-math',
  'check-tiers-fireworks',
  'check-topic-math',
  'check-hot-api',
  'check-search-api',
];

function run(name) {
  const file = path.join(root, 'tools', name + '.mjs');
  const r = spawnSync(process.execPath, [file], { stdio: 'inherit' });
  return r.status === 0;
}

let failed = 0;
console.log('== offline checks ==');
for (const name of OFFLINE) {
  console.log(`\n--- ${name}`);
  if (!run(name)) failed++;
}

if (runOptional) {
  console.log('\n== optional checks（外网 / 仓库外数据）==');
  let optionalFailed = 0;
  for (const name of OPTIONAL) {
    console.log(`\n--- ${name}（optional）`);
    if (!run(name)) optionalFailed++;
  }
  if (optionalFailed) {
    console.log(`\noptional 失败 ${optionalFailed} 项（默认不影响退出码；--strict 时失败）`);
    if (strict) failed += optionalFailed;
  }
} else {
  console.log('\n（optional：check-archive / check-mine-math / check-tiers-fireworks / '
    + 'check-topic-math / check-hot-api / check-search-api，用 --all 一起跑）');
}

if (failed) {
  console.log(`\n✗ ${failed} 项 offline 检查失败`);
  process.exit(1);
}
console.log('\n✓ offline 检查全部通过');

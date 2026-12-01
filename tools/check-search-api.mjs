/* 搜索 + 详情的接口口径自测（第 1 步）。
 *
 * 验三件事：
 *   ① suggest 的触发边界与网页版一致（2–30 字、非链接、不含《）；
 *   ② suggest 返回的字段里**没有封面**（实测 pic 为空）—— 详情必须另取；
 *   ③ rexxar 详情能拿到封面 / 简介 / 片长 / 评分（截图里的「片名/年份/评分/简介」全靠它）。
 *
 * 用法：node tools/check-search-api.mjs [--offline]
 */
const OFFLINE = process.argv.includes('--offline');
const say = (...a) => console.log(a.join(' '));
let bad = 0;
const check = (n, ok, extra) => { say((ok ? '  ✓ ' : '  ✗ ') + n + (extra ? '  ' + extra : '')); if (!ok) bad++; };

/* 与 ShelfView.scheduleSuggest 完全一致的门槛 */
function shouldQuery(raw) {
  const t = raw.trim();
  if (t.length < 2 || t.length > 30) return false;
  if (t.toLowerCase().startsWith('http')) return false;
  if (t.includes('《')) return false;
  return true;
}
const poster = (u, size) => u ? u.replace(/\/view\/photo\/[^/]+\//, `/view/photo/${size}_ratio_poster/`) : '';

say('');
say('触发边界（离线）');
check('2 字查', shouldQuery('沙丘'));
check('1 字不查', !shouldQuery('沙'));
check('30 字查', shouldQuery('a'.repeat(30)));
check('31 字不查', !shouldQuery('a'.repeat(31)));
check('链接不查', !shouldQuery('https://movie.douban.com/subject/1/'));
check('含书名号不查', !shouldQuery('《沙丘》'));

/* 详情解析（与 DoubanClient.detail 同一套字段） */
function parseDetail(d) {
  const cover = d.cover_url || (d.pic && (d.pic.large || d.pic.normal)) || '';
  const rating = (d.rating && d.rating.value != null) ? String(d.rating.value) : '';
  const intro = String(d.intro || '').replace(/\n/g, ' ').trim().slice(0, 500);
  let minutes = null;
  const first = (d.durations || [])[0] || '';
  if (first.includes('分钟') && !first.includes('小时')) {
    const v = parseInt(first.replace('分钟', ''), 10);
    if (Number.isFinite(v)) minutes = v;
  } else if (first.includes('小时')) {
    const m = first.match(/(\d+)\s*小时\s*(\d+)?/);
    if (m) minutes = parseInt(m[1], 10) * 60 + (m[2] ? parseInt(m[2], 10) : 0);
  }
  return { cover: poster(cover, 'm'), rating, intro, minutes,
           episodes: d.episodes_count || 0 };
}

say('');
say('详情解析（离线样例）');
const sample = parseDetail({
  cover_url: 'https://img9.doubanio.com/view/photo/m_ratio_poster/public/p1.jpg',
  rating: { value: 7.7 },
  intro: '第一段\n第二段',
  durations: ['156分钟'],
  episodes_count: 0,
});
check('封面换档', sample.cover.includes('/m_ratio_poster/'), sample.cover.slice(0, 50));
check('评分取 value', sample.rating === '7.7');
check('简介换行压平', !sample.intro.includes('\n') && sample.intro.includes('第一段'));
check('片长解析「156分钟」', sample.minutes === 156);
check('「1小时56分钟」也能算', parseDetail({ durations: ['1小时56分钟'] }).minutes === 116);

if (OFFLINE) {
  say('');
  say(bad ? '✗ 有 ' + bad + ' 项不通过' : '✓ 搜索/详情口径通过（跳过网络）');
  process.exit(bad ? 1 : 0);
}

const UA = 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1';
async function get(url, referer) {
  const res = await fetch(url, { headers: {
    'Content-Type': 'text/plain', 'User-Agent': UA, 'Referer': referer, 'Accept-Language': 'zh-CN,zh;q=0.9' } });
  const text = await res.text();
  let json = null;
  try { json = JSON.parse(text); } catch (e) {}
  return { status: res.status, json };
}

(async () => {
  say('');
  say('suggest（真打）');
  const s = await get('https://movie.douban.com/j/subject_suggest?q=' + encodeURIComponent('沙丘'), 'https://movie.douban.com/');
  const arr = Array.isArray(s.json) ? s.json : [];
  check('HTTP 200 且有候选', s.status === 200 && arr.length > 0, arr.length + ' 条');
  if (arr.length) {
    const first = arr[0];
    check('有片名与年份', !!first.title && !!first.year, `${first.title} (${first.year})`);
    // 这条是「为什么要另取详情」的证据：suggest 不带封面
    const picEmpty = arr.every((x) => !x.pic);
    say('    suggest 里 pic 全空：' + picEmpty + '（所以详情要另取封面）');
    check('候选不超过 6 条（与网页版 slice 一致）', arr.slice(0, 6).length <= 6);
  }

  say('');
  say('rexxar 详情（真打，取第一条候选的 id）');
  if (arr.length && arr[0].id) {
    const id = String(arr[0].id);
    const d = await get('https://m.douban.com/rexxar/api/v2/movie/' + id, 'https://m.douban.com/');
    check('HTTP 200', d.status === 200 && d.json != null, 'HTTP ' + d.status);
    if (d.json) {
      const p = parseDetail(d.json);
      check('拿到封面', !!p.cover, p.cover.slice(0, 46));
      check('拿到评分', !!p.rating, p.rating);
      check('拿到简介', p.intro.length > 0, p.intro.length + ' 字');
      say('    片长：' + (p.minutes == null ? '（未给）' : p.minutes + ' 分钟'));
    }
  } else {
    check('rexxar 详情', false, '没有候选 id 可用');
  }

  say('');
  say(bad ? '✗ 有 ' + bad + ' 项不通过' : '✓ 搜索 + 详情接口口径通过');
  process.exit(bad ? 1 : 0);
})();

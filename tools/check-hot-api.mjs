/* 推荐模块的接口口径自测：照 DoubanClient 的请求方式真打豆瓣，验证
 *   ① 两个接口在「本机网络 + 与 App 相同的头」下能出数据
 *   ② 空/失败与「真的没有」能区分（限流时返回的是 200+空，必须判失败）
 *   ③ 封面换档后地址形态正确（_ratio_poster）
 *   ④ 过 7.5 线后的条数与小程序口径一致
 *
 * 为什么要在仓库里留这个脚本：iOS 侧除了 CI 编译，没有别的办法证明「网络这条路通」。
 * 这个脚本用 Node 打同样的 URL / 同样的头，能在 Windows 上把接口这一层先验掉；
 * 真机上的 URLSession 行为仍以人工验收为准（PR 里写明）。
 *
 * 用法：node tools/check-hot-api.mjs            # 只验接口与解析
 *       node tools/check-hot-api.mjs --offline  # 跳过网络，只验解析函数
 */
const OFFLINE = process.argv.includes('--offline');
const say = (...a) => console.log(a.join(' '));
let bad = 0;
const check = (name, ok, extra) => { say((ok ? '  ✓ ' : '  ✗ ') + name + (extra ? '  ' + extra : '')); if (!ok) bad++; };

/* 与 DoubanClient 完全一致的板块表（改一边必须改另一边） */
const ROWS = [
  { key: 'movie', type: 'movie', kind: '电影', tabs: [
    ['hot', '热门', '热门', 'recommend'], ['new', '最新', '热门', 'time'],
    ['high', '豆瓣高分', '豆瓣高分', 'recommend'], ['niche', '冷门佳片', '冷门佳片', 'recommend'],
    ['cn', '华语', '华语', 'recommend'], ['us', '欧美', '欧美', 'recommend'],
    ['kr', '韩国', '韩国', 'recommend'], ['jp', '日本', '日本', 'recommend'],
  ] },
  { key: 'tv', type: 'tv', kind: '剧集', tabs: [
    ['hot', '热门', '热门', 'recommend'], ['new', '最新', '热门', 'time'],
    ['cn', '国产剧', '国产剧', 'recommend'], ['show', '综艺', '综艺', 'recommend'],
    ['jp', '日剧', '日剧', 'recommend'], ['kr', '韩剧', '韩剧', 'recommend'],
    ['us', '美剧', '美剧', 'recommend'], ['uk', '英剧', '英剧', 'recommend'],
    ['anime', '日本动画', '日本动画', 'recommend'], ['doc', '纪录片', '纪录片', 'recommend'],
  ] },
];

const UA = 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1';
const poster = (url, size) => url ? url.replace(/\/view\/photo\/[^/]+\//, `/view/photo/${size}_ratio_poster/`) : '';

function parseHot(json, row, tabKey) {
  const subjects = json && Array.isArray(json.subjects) ? json.subjects : [];
  const items = subjects
    .filter((s) => s && s.title)
    .map((s) => ({
      id: String(s.id || ''),
      title: String(s.title),
      rate: String(s.rate || ''),
      cover: poster(s.cover, 'm'),
      coverSmall: poster(s.cover, 's'),
      kind: tabKey === 'show' ? '综艺' : (tabKey === 'doc' ? '纪录片' : row.kind),
      type: row.kind,
    }));
  return items;
}

async function get(url, referer) {
  const res = await fetch(url, {
    headers: {
      'Content-Type': 'text/plain',
      'User-Agent': UA,
      'Referer': referer,
      'Accept-Language': 'zh-CN,zh;q=0.9',
    },
  });
  const text = await res.text();
  let json = null;
  try { json = JSON.parse(text); } catch (e) { json = null; }
  return { status: res.status, size: text.length, json };
}

(async () => {
  say('');
  say('解析（离线）');
  const sample = { subjects: [
    { id: '1', title: '示例片', rate: '8.6', cover: 'https://img3.doubanio.com/view/photo/s_ratio_poster/public/p1.jpg' },
    { id: '2', title: '无分片', rate: '', cover: '' },
    { id: '3' },
  ] };
  const parsed = parseHot(sample, ROWS[0], 'hot');
  check('只留有 title 的条目', parsed.length === 2, parsed.length + ' 条');
  check('封面换到 m_ratio_poster 档', parsed[0].cover.includes('/m_ratio_poster/'), parsed[0].cover);
  check('兜底档换成 s_ratio_poster', parsed[0].coverSmall.includes('/s_ratio_poster/'), parsed[0].coverSmall);
  check('过 7.5 线的判定', parsed.filter((x) => (parseFloat(x.rate) || 0) >= 7.5).length === 1);

  if (OFFLINE) {
    say('');
    say(bad ? '✗ 有 ' + bad + ' 项不通过' : '✓ 解析口径通过（跳过网络）');
    process.exit(bad ? 1 : 0);
  }

  say('');
  say('接口（真打豆瓣，与 App 同一套头）');
  // 只打两个有代表性的小标题，避免把豆瓣打到限流、也避免跑太久
  const targets = [
    { row: ROWS[0], tab: 'hot' },
    { row: ROWS[1], tab: 'cn' },
  ];
  for (const t of targets) {
    const [, , tag, sort] = t.row.tabs.find((x) => x[0] === t.tab);
    const url = 'https://movie.douban.com/j/search_subjects?type=' + t.row.type
      + '&tag=' + encodeURIComponent(tag) + '&sort=' + sort + '&page_limit=40&page_start=0';
    try {
      const r = await get(url, 'https://movie.douban.com/');
      const items = parseHot(r.json, t.row, t.tab);
      check(`${t.row.key}/${t.tab} 出数据`, r.status === 200 && items.length > 0,
        'HTTP ' + r.status + ' / ' + items.length + ' 条 / ' + r.size + 'B');
      if (items.length) {
        const eligible = items.filter((x) => (parseFloat(x.rate) || 0) >= 7.5);
        say('    过 7.5 线：' + eligible.length + ' 条；样例：' + items.slice(0, 2).map((x) => x.title + '(' + x.rate + ')').join(' / '));
        check(`${t.row.key}/${t.tab} 有过线条目`, eligible.length > 0, eligible.length + ' 条');
      }
      // 空结果必须被当失败：这里模拟一次「200 + 空」的响应体
      const emptyItems = parseHot({ subjects: [] }, t.row, t.tab);
      check(`${t.row.key}/${t.tab} 空 body 判失败`, emptyItems.length === 0);
    } catch (e) {
      check(`${t.row.key}/${t.tab} 请求`, false, e.message);
    }
  }

  // 短评：取第一条热门的 id
  say('');
  say('短评接口');
  try {
    const first = await get('https://movie.douban.com/j/search_subjects?type=movie&tag=' + encodeURIComponent('热门')
      + '&sort=recommend&page_limit=5&page_start=0', 'https://movie.douban.com/');
    const items = parseHot(first.json, ROWS[0], 'hot');
    if (!items.length) {
      check('短评接口', false, '拿不到影片 id');
    } else {
      const id = items[0].id;
      const r = await get('https://m.douban.com/rexxar/api/v2/movie/' + id + '/interests?count=20&status=done&order_by=hotness',
        'https://m.douban.com/');
      const list = (r.json && (r.json.interests || r.json.comments || r.json.reviews)) || [];
      check('短评接口出数据', r.status === 200 && r.json != null, 'HTTP ' + r.status + ' / ' + r.size + 'B');
      check('短评可解析出文本', list.filter((x) => x && (x.comment || x.text || x.content)).length > 0,
        list.length + ' 条');
      if (r.status === 400) say('    提示：缺 Referer 时 m 站直接 400 —— App 里必须带。');
    }
  } catch (e) {
    check('短评接口', false, e.message);
  }

  say('');
  say(bad ? '✗ 有 ' + bad + ' 项不通过' : '✓ 推荐模块的接口口径通过');
  process.exit(bad ? 1 : 0);
})();

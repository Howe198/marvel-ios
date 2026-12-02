/* 「点播」tab 跨源合并 / 分类解析自测（第六批第 2 步）。
 *
 * 本机没有 Swift 工具链，CI 只编 Swift、不跑 XCTest；这个脚本用与
 * MarvelChecklist/VodBrowseModel.swift（VodMerge）和 VodClient.swift（VodParser.parseClasses）
 * **同一套规则**的镜像跑边界，把「同名同年的片跨源并一条」钉住。
 * 数据里全部是假域名（example.test），不含任何真实源地址。
 *
 * 用法：node tools/check-vod-tab.mjs
 */
let bad = 0;
const say = (...a) => console.log(a.join(' '));
const check = (name, ok, extra = '') => {
  say((ok ? '  ✓ ' : '  ✗ ') + name + (extra ? '  ' + extra : ''));
  if (!ok) bad++;
};

// ---- 与 Swift MatchKey.norm 同规则的镜像 ----
const JUNK = " -_—–~～·・:：;；,，.。!！?？'\"“”‘’`()（）[]【】〈〉《》<>「」『』|/\\+*#@&";

function norm(raw) {
  let t = String(raw).replace(/\u3000/g, ' ');
  t = t.split('').filter((ch) => !JUNK.includes(ch)).join('');
  t = t.replace(/[（(]\d{4}[)）]|\d{4}年/g, '');
  return t.toLowerCase().trim();
}

function firstYear(raw) {
  const m = String(raw).match(/\d{4}/);
  return m ? Number(m[0]) : null;
}

// ---- 与 Swift VodMerge 同规则 ----
// 与 Swift VodMerge.stripBracketYear 同规则：只剥带括号 / 带「年」的年份，不剥裸 4 位数（片名「1917」）
function stripBracketYear(raw) {
  return String(raw).replace(/[（(]\d{4}[)）]|\d{4}年/g, '');
}

function key(name, year) {
  const y = firstYear(year);
  return norm(stripBracketYear(name)) + '#' + (y === null ? '' : String(y));
}

function merge(items) {
  const order = [];
  const groups = new Map();
  for (const it of items) {
    const k = key(it.name, it.year);
    if (!groups.has(k)) {
      groups.set(k, []);
      order.push(k);
    }
    groups.get(k).push(it);
  }
  return order.map((k) => {
    const list = groups.get(k);
    const head = list[0];
    const withPic = list.find((x) => x.pic);
    const withYear = list.find((x) => x.year);
    return {
      key: k,
      name: head.name,
      year: withYear ? withYear.year : '',
      pic: withPic ? withPic.pic : '',
      items: list,
    };
  });
}

// ---- 与 Swift VodParser.parseClasses 同规则 ----
function parseClasses(obj) {
  let rows = null;
  if (obj && !Array.isArray(obj) && typeof obj === 'object') {
    rows = Array.isArray(obj.class) ? obj.class : null;
    if (rows === null && obj.data && typeof obj.data === 'object') {
      rows = Array.isArray(obj.data.class) ? obj.data.class : null;
    }
  }
  if (rows === null) throw new Error('decoding');
  return rows
    .map((raw) => ({
      typeId: String(raw.type_id ?? '').trim(),
      name: String(raw.type_name ?? '').trim(),
    }))
    .filter((c) => c.name && c.typeId);
}

const item = (source, name, year, pic = '') => ({ sourceId: source, name, year, pic });

say('VodMerge.key');
check('片名里的年份括号先被剥掉（源站常见写法）', key('沙丘（2021）', '2021') === key('沙丘', '2021'),
  key('沙丘（2021）', '2021') + ' vs ' + key('沙丘', '2021'));
check('带「年」的写法同样剥掉', key('沙丘2021年', '2021') === key('沙丘', '2021'));
check('裸 4 位片名不被吃掉（1917）', key('1917', '2019') === norm('1917') + '#2019');
check('全角/半角标点不影响同一部片', key('蜘蛛侠：英雄无归', '2021') === key('蜘蛛侠 英雄无归', '2021-12-17'));
check('同年 → 同 key', key('沙丘', '2021') === key('沙丘', '2021'));
check('不同年 → 不同 key', key('沙丘', '2021') !== key('沙丘', '1984'));
check('无年份与有年份不同 key（不猜）', key('沙丘', '') !== key('沙丘', '2021'));
check('年份取第一个 4 位数字', firstYear('2021-10-22') === 2021 && firstYear('暂无') === null);

say('VodMerge.merge');
const m1 = merge([
  item('s1', '沙丘', '2021', 'https://a.example.test/1.jpg'),
  item('s2', '沙丘', '2021', ''),
  item('s1', '沙丘', '1984', 'https://a.example.test/2.jpg'),
]);
check('同名同年跨源并一条', m1.length === 2, 'groups=' + m1.length);
check('并入的那条带两个源', m1[0].items.length === 2);
check('顺序按先出现（2021 在前）', m1[0].year === '2021' && m1[1].year === '1984');
check('海报取第一条非空', m1[0].pic === 'https://a.example.test/1.jpg');

const m2 = merge([item('s1', '无年份片', ''), item('s2', '无年份片', '')]);
check('都没有年份时按片名并一条', m2.length === 1 && m2[0].items.length === 2);

const m3 = merge([item('s1', '某片', ''), item('s1', '某片', '2020')]);
check('一条有年份、一条没有 → 不合并（宁可多一条也不错配）', m3.length === 2);

const m4 = merge([item('s1', 'A 片', '2020'), item('s2', 'a片', '2020')]);
check('大小写/空格差异仍合并', m4.length === 1 && m4[0].items.length === 2);

say('VodParser.parseClasses');
const c1 = parseClasses({ class: [{ type_id: 1, type_name: '电影' }, { type_id: 2, type_name: '连续剧' }] });
check('顶层 class 解析', c1.length === 2 && c1[1].typeId === '2' && c1[1].name === '连续剧');
const c2 = parseClasses({ data: { class: [{ type_id: 9, type_name: '动漫' }] } });
check('嵌在 data.class 也认', c2.length === 1 && c2[0].name === '动漫');
const c3 = parseClasses({ class: [{ type_id: '', type_name: '空 id' }, { type_id: 3, type_name: '  ' }, { type_id: 4, type_name: '纪录片' }] });
check('缺 id / 缺名 的项被丢掉', c3.length === 1 && c3[0].name === '纪录片');
let threw = false;
try { parseClasses({ list: [] }); } catch { threw = true; }
check('没有 class 数组 → 报错（不当成「没有分类」）', threw === true);

say('');
say(bad === 0 ? '全部通过' : `失败 ${bad} 项`);
process.exit(bad === 0 ? 0 : 1);
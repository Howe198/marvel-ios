/* 自动生成，请勿手改 —— 源文件 tools/drpy-vendor/drpy-host.shim.js（本仓库自有代码，MIT）。
 *
 * 宿主垫片：drpy-core-lite 不含 DOM 解析，也没有 pdfh / pdfa / pd / joinUrl / local，
 * 而 drpy2 在加载时就引用它们（const defaultParser={pdfh,...}、urljoin→joinUrl）。
 * 这里补最小实现，能力边界写在源文件顶部注释里。
 * 生成命令：node tools/build-drpy-runtime.mjs
 */

/* drpy 宿主最小垫片（本仓库自有代码，不是上游第三方代码；许可证随本仓库项目）。
 *
 * 为什么需要它：drpy2 在**加载时**就执行 `const defaultParser={pdfh:pdfh,pdfa:pdfa,pd:pd}`
 * 与 `urljoin()`→`joinUrl()`，而 drpy-core-lite 只导出 CryptoJS / JSEncrypt / JSON5 /
 * JSONPath / NODERSA / TextEncoder / TextDecoder / WebAssembly / cheerio(=jinja2+jp) /
 * gbkTool / jinja / pako / 模板 / Buffer，**不含 DOM 解析，也没有 pdfh/pdfa/pd/joinUrl**。
 * 这几个在原版 drpy-node 里是宿主注入的。缺了它们 drpy2 连加载都会抛
 * `ReferenceError: pdfh is not defined`。
 *
 * 所以这里用纯 JS 补四个最小实现（不依赖任何宿主对象，JSCore 可直接跑）：
 *   · joinUrl(from, to)          相对地址拼接（detail 会用到）
 *   · pdfh(html, parse)          取文本 / 取属性，支持 `a&&.b&&Text` 链式
 *   · pdfa(html, parse)          取元素列表（返回元素 outerHTML 字符串数组）
 *   · pd(html, parse)            = pdfh（URL 归一化由 drpy2 的 pd2 自己做）
 *
 * 明确的能力边界（PR 里同步声明，不假装等价 cheerio）：
 *   · 选择器只支持：标签名、`*`、`.class`、`#id`、后代（空格）与子代（`>`）、
 *     `[attr]` / `[attr=v]` / `[attr^=v]` / `[attr$=v]` / `[attr*=v]` / `[attr~=v]`、
 *     `:eq(n)` / `:lt(n)` / `:gt(n)` / `:first` / `:last`；
 *   · 不支持 `:nth-child` / `:not` / 属性大小写不敏感标志 / cheerio 私有扩展；
 *   · 不是完整 HTML5 解析器：按标签栈容错解析，script/style 按原始文本跳过；
 *   · `body` / `html` 视作虚拟根节点（片段的根）。
 *
 * 生成方式：tools/build-drpy-runtime.mjs 原样拷贝到 MarvelChecklist/Drpy/drpy-host.global.js。
 */
(function (g) {
  'use strict';

  // MARK: - joinUrl

  function absoluteOf(url) {
    var m = /^([a-zA-Z][a-zA-Z0-9+.-]*:)\/\//.exec(url || '');
    return m ? m[1] : '';
  }

  function squeeze(path) {
    // 折叠 `.` / `..` 段与重复斜杠（保留开头的单个斜杠）
    var lead = path.charAt(0) === '/' ? '/' : '';
    var segs = path.split('/');
    var out = [];
    for (var i = 0; i < segs.length; i++) {
      var s = segs[i];
      if (s === '' || s === '.') continue;
      if (s === '..') { out.pop(); continue; }
      out.push(s);
    }
    return lead + out.join('/');
  }

  function joinUrl(fromPath, nowPath) {
    fromPath = fromPath || '';
    nowPath = nowPath || '';
    if (!nowPath) return fromPath;
    if (absoluteOf(nowPath)) return nowPath;
    if (nowPath.slice(0, 2) === '//') return (absoluteOf(fromPath) || 'https:') + nowPath;
    if (nowPath.charAt(0) === '#') return fromPath.split('#')[0] + nowPath;
    var base = fromPath.split('#')[0];
    var q = base.indexOf('?');
    var baseNoQuery = q >= 0 ? base.slice(0, q) : base;
    if (nowPath.charAt(0) === '?') return baseNoQuery + nowPath;
    var scheme = absoluteOf(baseNoQuery);
    if (!scheme) return nowPath;
    var hostStart = scheme.length + 2;
    var slash = baseNoQuery.indexOf('/', hostStart);
    var origin = slash < 0 ? baseNoQuery : baseNoQuery.slice(0, slash);
    var path = slash < 0 ? '/' : baseNoQuery.slice(slash);
    if (nowPath.charAt(0) === '/') return origin + squeeze(nowPath);
    var dir = path.slice(0, path.lastIndexOf('/') + 1);
    return origin + squeeze(dir + nowPath);
  }

  // MARK: - 迷你 DOM

  var VOID_TAGS = {
    area: 1, base: 1, br: 1, col: 1, embed: 1, hr: 1, img: 1, input: 1,
    link: 1, meta: 1, param: 1, source: 1, track: 1, wbr: 1,
  };
  var RAW_TAGS = { script: 1, style: 1, textarea: 1, title: 1 };

  function decodeEntities(text) {
    if (!text || text.indexOf('&') < 0) return text || '';
    return text.replace(/&(#x?[0-9a-fA-F]+|[a-zA-Z]+);/g, function (all, key) {
      if (key.charAt(0) === '#') {
        var code = key.charAt(1) === 'x' || key.charAt(1) === 'X'
          ? parseInt(key.slice(2), 16) : parseInt(key.slice(1), 10);
        return isFinite(code) ? String.fromCharCode(code) : all;
      }
      var named = {
        amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: '\u00a0',
        copy: '\u00a9', hellip: '\u2026', mdash: '\u2014', ndash: '\u2013',
      };
      return Object.prototype.hasOwnProperty.call(named, key) ? named[key] : all;
    });
  }

  function makeNode(tag, attrs, parent) {
    return { tag: tag, attrs: attrs || {}, children: [], parent: parent || null };
  }

  function makeText(text, parent) {
    return { tag: '#text', text: text, children: [], parent: parent || null };
  }

  function parseAttrs(raw) {
    var attrs = {};
    var re = /([^\s"'>\/=]+)(?:\s*=\s*("([^"]*)"|'([^']*)'|([^\s"'>]*)))?/g;
    var m;
    while ((m = re.exec(raw))) {
      var name = m[1].toLowerCase();
      var value = m[3] !== undefined ? m[3] : (m[4] !== undefined ? m[4] : (m[5] !== undefined ? m[5] : ''));
      if (!Object.prototype.hasOwnProperty.call(attrs, name)) attrs[name] = decodeEntities(value);
    }
    return attrs;
  }

  function parseHTML(html) {
    var doc = makeNode('#document', {}, null);
    var stack = [doc];
    var i = 0;
    var n = html.length;
    // H6：整段小写只算一次，不在每个 RAW_TAGS 分支里重复 html.toLowerCase()（O(n²)）。
    var lower = html.toLowerCase();
    while (i < n) {
      var lt = html.indexOf('<', i);
      if (lt < 0) {
        pushText(stack[stack.length - 1], html.slice(i));
        break;
      }
      if (lt > i) pushText(stack[stack.length - 1], html.slice(i, lt));
      if (html.substr(lt, 4) === '<!--') {
        var endComment = html.indexOf('-->', lt + 4);
        i = endComment < 0 ? n : endComment + 3;
        continue;
      }
      if (html.substr(lt, 2) === '<!') {
        var endDecl = html.indexOf('>', lt);
        i = endDecl < 0 ? n : endDecl + 1;
        continue;
      }
      var close = html.indexOf('>', lt);
      if (close < 0) {
        pushText(stack[stack.length - 1], html.slice(lt));
        break;
      }
      var raw = html.slice(lt + 1, close);
      var tagName = (raw.split(/\s/)[0] || '').toLowerCase();
      if (raw.charAt(0) === '/') {
        var closing = tagName.replace('/', '');
        for (var d = stack.length - 1; d > 0; d--) {
          if (stack[d].tag === closing) { stack.length = d; break; }
        }
        i = close + 1;
        continue;
      }
      var selfClose = /\/\s*$/.test(raw);
      var node = makeNode(tagName, parseAttrs(raw.slice(tagName.length)), stack[stack.length - 1]);
      stack[stack.length - 1].children.push(node);
      i = close + 1;
      if (selfClose || VOID_TAGS[tagName]) continue;
      if (RAW_TAGS[tagName]) {
        var endRaw = lower.indexOf('</' + tagName, i);
        var rawEnd = endRaw < 0 ? n : endRaw;
        if (rawEnd > i) node.children.push(makeText(html.slice(i, rawEnd), node));
        var endRawClose = rawEnd < n ? html.indexOf('>', rawEnd) : -1;
        i = endRawClose < 0 ? n : endRawClose + 1;
        continue;
      }
      stack.push(node);
    }
    return doc;
  }

  function pushText(parent, text) {
    if (!text) return;
    parent.children.push(makeText(decodeEntities(text), parent));
  }

  function attrOf(node, name) {
    if (!node || !node.attrs) return '';
    return node.attrs[String(name).toLowerCase()] == null ? '' : node.attrs[String(name).toLowerCase()];
  }

  function textOf(node) {
    if (!node) return '';
    if (node.tag === '#text') return node.text || '';
    var out = '';
    for (var i = 0; i < node.children.length; i++) out += textOf(node.children[i]);
    return out;
  }

  function innerOf(node) {
    if (!node || node.tag === '#text') return '';
    var out = '';
    for (var i = 0; i < node.children.length; i++) out += outerOf(node.children[i]);
    return out;
  }

  function outerOf(node) {
    if (!node) return '';
    if (node.tag === '#text') return node.text || '';
    if (node.tag === '#document') return innerOf(node);
    var out = '<' + node.tag;
    for (var k in node.attrs) {
      if (Object.prototype.hasOwnProperty.call(node.attrs, k)) {
        out += ' ' + k + '="' + String(node.attrs[k]).replace(/"/g, '&quot;') + '"';
      }
    }
    out += '>';
    if (VOID_TAGS[node.tag]) return out;
    return out + innerOf(node) + '</' + node.tag + '>';
  }

  // MARK: - 选择器

  function parseCompound(raw) {
    var comp = { tag: '', id: '', classes: [], attrs: [], pseudos: [] };
    var re = /([.#]?[^\s.#\[\]:>]+)|\[([^\]]*)\]|:([a-zA-Z-]+)(?:\(([^)]*)\))?/g;
    var m;
    while ((m = re.exec(raw))) {
      if (m[1]) {
        var tok = m[1];
        if (tok.charAt(0) === '.') comp.classes.push(tok.slice(1));
        else if (tok.charAt(0) === '#') comp.id = tok.slice(1);
        else if (tok !== '*') comp.tag = tok.toLowerCase();
      } else if (m[2] !== undefined) {
        var body = m[2];
        var am = /^\s*([^\s~^$*=|]+)\s*(?:([~^$*|]?=)\s*(.*))?$/.exec(body);
        if (am) {
          var v = am[3];
          if (v === undefined) v = undefined;
          else if ((v.charAt(0) === '"' && v.slice(-1) === '"') || (v.charAt(0) === "'" && v.slice(-1) === "'")) v = v.slice(1, -1);
          comp.attrs.push({ name: am[1].toLowerCase(), op: am[2] || '', value: v });
        }
      } else if (m[3]) {
        comp.pseudos.push({ name: m[3].toLowerCase(), arg: m[4] });
      }
    }
    return comp;
  }

  function classList(node) {
    var raw = attrOf(node, 'class');
    return raw ? raw.split(/\s+/) : [];
  }

  function matchesCompound(node, comp) {
    if (node === doc) {
      // 虚拟根：body / html / * 视为命中，其余标签不命中
      if (comp.id || comp.classes.length || comp.attrs.length) return false;
      return !comp.tag || comp.tag === 'body' || comp.tag === 'html';
    }
    if (!node || node.tag === '#text') return false;
    if (comp.tag && comp.tag !== '*' && node.tag !== comp.tag) return false;
    if (comp.id && attrOf(node, 'id') !== comp.id) return false;
    if (comp.classes.length) {
      var cls = classList(node);
      for (var i = 0; i < comp.classes.length; i++) {
        if (cls.indexOf(comp.classes[i]) < 0) return false;
      }
    }
    for (var j = 0; j < comp.attrs.length; j++) {
      var a = comp.attrs[j];
      var have = attrOf(node, a.name);
      if (a.op === '') { if (!(a.name in node.attrs)) return false; continue; }
      if (a.op === '=') { if (have !== a.value) return false; continue; }
      if (a.op === '^=') { if (!a.value || have.indexOf(a.value) !== 0) return false; continue; }
      if (a.op === '$=') { if (!a.value || have.slice(-a.value.length) !== a.value) return false; continue; }
      if (a.op === '*=') { if (!a.value || have.indexOf(a.value) < 0) return false; continue; }
      if (a.op === '~=') { if (have.split(/\s+/).indexOf(a.value) < 0) return false; continue; }
      return false;
    }
    for (var p = 0; p < comp.pseudos.length; p++) {
      var ps = comp.pseudos[p];
      if (ps.name === 'first-child' || ps.name === 'last-child') {
        if (!node.parent) return false;
        var sibs = node.parent.children.filter(function (c) { return c.tag !== '#text'; });
        var idx = sibs.indexOf(node);
        if (ps.name === 'first-child' ? idx !== 0 : idx !== sibs.length - 1) return false;
      } else if (ps.name !== 'eq' && ps.name !== 'lt' && ps.name !== 'gt' &&
                 ps.name !== 'first' && ps.name !== 'last') {
        return false; // 不认识的伪类 → 不命中（不猜语义）
      }
    }
    return true;
  }

  function splitParts(selector) {
    var parts = [];
    var buf = '';
    var comb = ' ';
    var depth = 0;
    for (var i = 0; i < selector.length; i++) {
      var ch = selector.charAt(i);
      if (ch === '(') depth++;
      if (ch === ')') depth--;
      if (depth === 0 && (ch === '>' || /\s/.test(ch))) {
        if (buf.trim()) {
          parts.push({ comb: parts.length ? comb : ' ', compound: buf.trim() });
          buf = '';
          comb = ' ';
        }
        // H6：空白不能把刚读到的 `>` 重置成后代组合符。
        // 例：`.a > span` 必须先 push `.a`，随后读到空格时保持 comb='>'。
        if (ch === '>') comb = '>';
        continue;
      }
      buf += ch;
    }
    if (buf.trim()) parts.push({ comb: parts.length ? comb : ' ', compound: buf.trim() });
    return parts;
  }

  // H6：改成显式栈，避免恶意/畸形深 HTML 把 JS 调用栈打爆；同时限深、限节点数。
  var MAX_DEPTH = 512;
  var MAX_NODES = 100000;
  function descendants(node, out) {
    var stack = [{ n: node, d: 0 }];
    while (stack.length) {
      var item = stack.pop();
      if (item.d >= MAX_DEPTH) continue;
      var children = item.n.children || [];
      for (var i = children.length - 1; i >= 0; i--) {
        var c = children[i];
        if (c.tag === '#text') continue;
        out.push(c);
        if (out.length >= MAX_NODES) return out;
        stack.push({ n: c, d: item.d + 1 });
      }
    }
    return out;
  }

  function applyIndexPseudos(list, comp) {
    var out = list;
    for (var i = 0; i < comp.pseudos.length; i++) {
      var ps = comp.pseudos[i];
      if (ps.name === 'eq') out = [out[parseInt(ps.arg, 10)]].filter(Boolean);
      else if (ps.name === 'lt') out = out.slice(0, Math.max(0, parseInt(ps.arg, 10)));
      else if (ps.name === 'gt') out = out.slice(Math.max(0, parseInt(ps.arg, 10) + 1));
      else if (ps.name === 'first') out = out.slice(0, 1);
      else if (ps.name === 'last') out = out.slice(-1);
    }
    return out;
  }

  var doc = makeNode('#document', {}, null);

  function selectNodes(roots, selector) {
    var parts = splitParts(selector);
    var current = roots;
    for (var i = 0; i < parts.length; i++) {
      var comp = parseCompound(parts[i].compound);
      var candidates = [];
      for (var r = 0; r < current.length; r++) {
        var node = current[r];
        if (parts[i].comb === '>') {
          for (var c = 0; c < node.children.length; c++) {
            if (node.children[c].tag !== '#text') candidates.push(node.children[c]);
          }
        } else {
          candidates.push(node);
          if (node.children && node.children.length) descendants(node, candidates);
        }
      }
      var matched = [];
      for (var k = 0; k < candidates.length; k++) {
        if (matchesCompound(candidates[k], comp)) matched.push(candidates[k]);
      }
      current = applyIndexPseudos(matched, comp);
      if (!current.length) return [];
    }
    return current;
  }

  // MARK: - pdfh / pdfa / pd

  var DIRECTIVES = { text: 'Text', html: 'Html', innerhtml: 'Html', outerhtml: 'outerHtml' };

  // 常见标签名：pdfh 末段是裸标识符时，用它区分「标签选择器」和「属性名」。
  // 注意 `title` 不在此列：`pdfh(html, '.item&&a&&title')` 取 title 属性远比取 <title> 常见。
  var TAG_WORDS = ('a abbr article aside audio b body br button div dl dt dd em form frame ' +
    'h1 h2 h3 h4 h5 h6 head header hr html i iframe img input label li main nav ol option p ' +
    'pre section select small source span strong table tbody td th thead tr u ul video').split(' ');

  function trimAll(s) { return String(s == null ? '' : s).trim(); }

  function isExplicitDirective(token) {
    return !!DIRECTIVES[String(token).toLowerCase()];
  }

  /// pdfh 的末段：Text/Html/outerHtml，或看起来像属性名（裸标识符且不是标签名）。
  function isDirective(token) {
    if (!token) return false;
    if (isExplicitDirective(token)) return true;
    if (!/^[A-Za-z_][-\w:.]*$/.test(token)) return false;
    return TAG_WORDS.indexOf(token.toLowerCase()) < 0;
  }

  function readDirective(node, directive) {
    if (!node) return '';
    var key = DIRECTIVES[directive.toLowerCase()];
    if (key === 'Text') return trimAll(textOf(node));
    if (key === 'Html') return innerOf(node);
    if (key === 'outerHtml') return outerOf(node);
    return trimAll(attrOf(node, directive));
  }

  function prepare(html) {
    if (html && typeof html === 'object' && typeof html.toString === 'function') html = String(html);
    if (typeof html !== 'string' || !html.trim()) return null;
    doc = parseHTML(html);
    return doc;
  }

  function extract(html, parse, forceAttr) {
    var root = prepare(html);
    parse = trimAll(parse);
    if (!root || !parse) return { value: '', directive: '' };
    var segs = parse.split('&&').map(trimAll).filter(Boolean);
    if (!segs.length) return { value: '', directive: '' };
    var directive = '';
    if (segs.length > 1) {
      var last = segs[segs.length - 1];
      if (forceAttr ? (isExplicitDirective(last) || /^[A-Za-z_][-\w:.]*$/.test(last)) : isDirective(last)) {
        directive = segs.pop();
      }
    }
    var nodes = [root];
    for (var i = 0; i < segs.length; i++) {
      nodes = selectNodes(nodes, segs[i]);
      if (!nodes.length) return { value: '', directive: directive };
      if (i < segs.length - 1) nodes = [nodes[0]];
    }
    return { value: readDirective(nodes[0], directive || 'Text'), directive: directive };
  }

  function pdfh(html, parse) {
    return extract(html, parse, false).value;
  }

  function pdfa(html, parse) {
    var root = prepare(html);
    parse = trimAll(parse);
    if (!root || !parse) return [];
    var segs = parse.split('&&').map(trimAll).filter(Boolean);
    if (!segs.length) return [];
    var directive = '';
    // 列表收集器本身就是末段选择器，只有显式 Text/Html/outerHtml 才当指令
    if (segs.length > 1 && isExplicitDirective(segs[segs.length - 1])) directive = segs.pop();
    var nodes = [root];
    for (var i = 0; i < segs.length; i++) {
      nodes = selectNodes(nodes, segs[i]);
      if (!nodes.length) return [];
      if (i < segs.length - 1) nodes = [nodes[0]];
    }
    var out = [];
    for (var j = 0; j < nodes.length; j++) {
      out.push(directive ? readDirective(nodes[j], directive) : outerOf(nodes[j]));
    }
    return out;
  }

  /// pd = 取属性；末段一律按属性名解释，URL 类属性在有 baseUrl 时补成绝对地址
  /// （drpy2 的 jq 分支把 base_url 传给宿主 pd，原版宿主在这里做 urljoin）。
  function pd(html, parse, baseUrl) {
    var got = extract(html, parse, true);
    var name = got.directive;
    if (!got.value || !name || DIRECTIVES[name.toLowerCase()]) return got.value;
    if (/^(https?|ftp|magnet|thunder|ws):/i.test(got.value) || got.value.slice(0, 2) === '//') {
      return /^[a-zA-Z][\w+.-]*:/.test(got.value) ? got.value : joinUrl(baseUrl || '', got.value);
    }
    if (!/^(url|src|href|-original|-src|-play|-url|style)$/.test(name.toLowerCase())) return got.value;
    return baseUrl ? joinUrl(baseUrl, got.value) : got.value;
  }

  if (typeof g.joinUrl !== 'function') g.joinUrl = joinUrl;
  if (typeof g.pdfh !== 'function') g.pdfh = pdfh;
  if (typeof g.pdfa !== 'function') g.pdfa = pdfa;
  if (typeof g.pd !== 'function') g.pd = pd;

  /* L4：drpy2 里 `var fetch;` 是浏览器遗留（只有 headers.cookie 取 URL 时用一次）。
   * JavaScriptCore 没有 fetch，这里把它安全地映射到宿主 req：
   * 同步返回文本、只允许 http(s)、沿用 req 的主机拦截与响应上限。
   * 不提供 setTimeout / setInterval：JSCore 没有事件循环，定时器无法可靠执行；
   * drpy2 当前版本也没有调用它们（tools/check-drpy.mjs 会检查）。 */
  if (typeof g.fetch !== 'function') {
    g.fetch = function (url, opts) {
      if (typeof g.req !== 'function') throw new Error('宿主 req 不可用');
      var res = g.req(String(url), opts || {});
      var code = res && typeof res.statusCode === 'number' ? res.statusCode : 0;
      if (code < 200 || code >= 300) {
        throw new Error('fetch 失败：' + ((res && (res.error || code)) || 'unknown'));
      }
      return res.content;
    };
  }

  // drpy2 的 getItem / setItem 依赖宿主的 `local`（原版是本地 KV）。
  // 这里只给**内存**实现：不落盘、不读文件、不碰 UserDefaults / 存档；
  // 进程（JSContext）一换就清空。没有它 drpy2 的 getHtml 会直接 ReferenceError。
  if (!g.local) {
    var store = {};
    g.local = {
      get: function (ruleKey, key) {
        var bucket = store[ruleKey] || {};
        return Object.prototype.hasOwnProperty.call(bucket, key) ? bucket[key] : null;
      },
      set: function (ruleKey, key, value) {
        if (!store[ruleKey]) store[ruleKey] = {};
        store[ruleKey][key] = value;
        return true;
      },
      delete: function (ruleKey, key) {
        if (store[ruleKey]) delete store[ruleKey][key];
        return true;
      },
      clear: function (ruleKey) { delete store[ruleKey]; return true; },
    };
  }
})(typeof globalThis !== 'undefined' ? globalThis : this);

#!/usr/bin/env node
/**
 * game-patch.js — 反物质维度（Steam / Electron）补丁工具
 *
 * 一次写入两种补丁，都基于同一份“原版快照”，所以可以反复切换：
 *   1) 联动补丁：main.js 顶部打开 CDP 调试端口，辅助面板靠它读写游戏状态
 *   2) 汉化补丁：AppFiles/js/zh.js + index.html 挂载脚本（简体中文）
 *
 * 用法：
 *   node tools/game-patch.js status   [--game <安装目录或 exe>]
 *   node tools/game-patch.js install  [--game <...>] [--locale zh|en] [--port 9333]
 *   node tools/game-patch.js restore  [--game <...>]
 *
 *   install --locale zh  → 联动 + 汉化
 *   install --locale en  → 只保留联动（英文界面）
 *   restore              → 完全还原原版（丢汉化和联动）
 *
 * 原版快照：<游戏目录>/resources/app.asar.orig（首次打补丁时自动生成，约 68MB）
 *
 * 输出：单行 JSON（"--json" 可省略，始终输出 JSON），失败时退出码非 0。
 */
'use strict';

const fs = require('fs');
const path = require('path');

const ROOT = path.resolve(__dirname, '..');
const ASSETS = path.join(ROOT, 'assets');
const ZH_SRC = path.join(ASSETS, 'zh.js');

const CDP_MARK = '/*adsk-cdp*/';
const ZH_BEGIN = '<!--adsk:zh-->';
const ZH_END = '<!--/adsk:zh-->';

// ---------------------------------------------------------------- args
function parseArgs(argv) {
  const out = { _: [] };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a.startsWith('--')) {
      const key = a.slice(2);
      const next = argv[i + 1];
      if (next && !next.startsWith('--')) { out[key] = next; i++; }
      else out[key] = true;
    } else out._.push(a);
  }
  return out;
}

// ---------------------------------------------------------------- asar
function readHeader(file) {
  const fd = fs.openSync(file, 'r');
  try {
    const b = Buffer.alloc(8);
    fs.readSync(fd, b, 0, 8, 0);
    const size = b.readUInt32LE(4);
    if (size <= 0 || size > 64 * 1024 * 1024) throw new Error('bad asar header size: ' + size);
    const hb = Buffer.alloc(size);
    fs.readSync(fd, hb, 0, size, 8);
    const jsonLen = hb.readUInt32LE(4);
    const header = JSON.parse(hb.subarray(8, 8 + jsonLen).toString('utf8'));
    return { header, dataOffset: 8 + size, headerBytes: size };
  } finally {
    fs.closeSync(fd);
  }
}

function nodeAt(header, rel) {
  let n = header;
  for (const seg of rel.split('/')) {
    if (!n || !n.files || !n.files[seg]) return null;
    n = n.files[seg];
  }
  return n;
}

function readEntry(asar, info, rel) {
  const n = nodeAt(info.header, rel);
  if (!n || n.files) return null;
  const fd = fs.openSync(asar, 'r');
  try {
    const buf = Buffer.alloc(n.size);
    if (n.size > 0) fs.readSync(fd, buf, 0, n.size, info.dataOffset + parseInt(n.offset, 10));
    return buf;
  } finally {
    fs.closeSync(fd);
  }
}

function listFiles(header) {
  const out = [];
  (function walk(node, rel) {
    for (const [name, child] of Object.entries(node.files || {})) {
      const p = rel ? rel + '/' + name : name;
      if (child.files) { walk(child, p); continue; }
      if (child.unpacked) continue;             // 留在 app.asar.unpacked，头部原样保留
      out.push([p, child]);
    }
  })(header, '');
  return out;
}

/** 用 overrides 覆盖/新增文件，drop 里的路径从包里删掉，其余原样搬运 */
function repack(srcAsar, info, outFile, overrides, drop) {
  const fd = fs.openSync(srcAsar, 'r');
  const header = JSON.parse(JSON.stringify(info.header));
  const flat = listFiles(header).filter(([p]) => !drop.has(p));

  // 先把被删的节点从头部摘掉
  for (const p of drop) {
    const parts = p.split('/');
    let n = header;
    for (let i = 0; i < parts.length - 1 && n; i++) n = n.files ? n.files[parts[i]] : null;
    if (n && n.files) delete n.files[parts[parts.length - 1]];
  }

  let offset = 0;
  const chunks = [];
  try {
    for (const [p, node] of flat) {
      const buf = overrides.has(p) ? overrides.get(p) : (() => {
        const b = Buffer.alloc(node.size);
        if (node.size > 0) fs.readSync(fd, b, 0, node.size, info.dataOffset + parseInt(node.offset, 10));
        return b;
      })();
      node.offset = String(offset);
      node.size = buf.length;
      offset += buf.length;
      chunks.push(buf);
      overrides.delete(p);
    }
  } finally {
    fs.closeSync(fd);
  }

  // 新文件（zh.js 等）
  for (const [p, buf] of overrides) {
    const parts = p.split('/');
    let n = header;
    for (let i = 0; i < parts.length - 1; i++) {
      n.files[parts[i]] = n.files[parts[i]] || { files: {} };
      n = n.files[parts[i]];
    }
    n.files[parts[parts.length - 1]] = { size: buf.length, offset: String(offset) };
    offset += buf.length;
    chunks.push(buf);
  }

  // 结构与 Electron 一致：[u32 4][u32 payloadSize][u32 jsonLen+4][u32 jsonLen][json][files]
  const json = Buffer.from(JSON.stringify(header));
  const head = Buffer.alloc(8);
  head.writeUInt32LE(4, 0);
  head.writeUInt32LE(8 + json.length, 4);

  const payload = Buffer.alloc(8 + json.length);
  payload.writeUInt32LE(4 + json.length, 0);
  payload.writeUInt32LE(json.length, 4);
  json.copy(payload, 8);

  const out = fs.openSync(outFile, 'w');
  try {
    fs.writeSync(out, head);
    fs.writeSync(out, payload);
    for (const c of chunks) fs.writeSync(out, c);
  } finally {
    fs.closeSync(out);
  }
  return { files: flat.length + (overrides.size || 0), bytes: offset };
}

// ---------------------------------------------------------------- helpers
function resolveGameDir(arg) {
  let p = arg;
  if (!p) {
    const cfgPath = path.join(ROOT, 'config.json');
    if (fs.existsSync(cfgPath)) {
      try { p = JSON.parse(fs.readFileSync(cfgPath, 'utf8')).gamePath; } catch (e) { /* ignore */ }
    }
  }
  if (!p) throw new Error('未指定游戏目录（--game <path>）');
  p = path.resolve(p);
  if (!fs.existsSync(p)) throw new Error('路径不存在：' + p);
  if (fs.statSync(p).isFile()) p = path.dirname(p);
  let dir = p;
  if (!fs.existsSync(path.join(dir, 'resources'))) {
    // 传进来的是 resources 目录
    if (path.basename(dir).toLowerCase() === 'resources') dir = path.dirname(dir);
  }
  if (!fs.existsSync(path.join(dir, 'resources', 'app.asar'))) {
    throw new Error('没找到 resources/app.asar：' + dir);
  }
  return dir;
}

function hasZh(info) { return !!nodeAt(info.header, 'AppFiles/js/zh.js'); }

function readMainJs(gameDir, info) {
  try { return (readEntry(path.join(gameDir, 'resources', 'app.asar'), info, 'main.js') || Buffer.alloc(0)).toString('utf8'); }
  catch (e) { return ''; }
}

function cdpPortOf(mainText) {
  const m = mainText.match(/remote-debugging-port['"]\s*,\s*['"](\d+)/);
  return m ? parseInt(m[1], 10) : 0;
}

function assertWritable(asar) {
  try {
    const fd = fs.openSync(asar, 'r+');
    fs.closeSync(fd);
  } catch (e) {
    throw new Error('app.asar 正被占用，请先完全退出游戏再试。');
  }
}

function replaceAsar(tmpOut, asar) {
  try {
    fs.rmSync(asar, { force: true });
    fs.renameSync(tmpOut, asar);
  } catch (e) {
    try { fs.rmSync(tmpOut, { force: true }); } catch (_) { /* ignore */ }
    if (/EPERM|EBUSY|EACCES/.test(String((e && e.code) || '') + String(e && e.message))) {
      throw new Error('写入失败：app.asar 被占用，请完全退出游戏后再试。');
    }
    throw e;
  }
}

/** 原版快照：优先无汉化的备份 */
function ensureOrig(gameDir) {
  const res = path.join(gameDir, 'resources');
  const orig = path.join(res, 'app.asar.orig');
  const cur = path.join(res, 'app.asar');

  if (fs.existsSync(orig)) {
    // Steam 更新过游戏？当前包里既没汉化也没有我们的联动标记，且比快照新 → 用新原版重建快照
    try {
      const ci = readHeader(cur);
      const curMain = (readEntry(cur, ci, 'main.js') || '').toString('utf8');
      const vanilla = !hasZh(ci) && !/remote-debugging-port/.test(curMain);
      if (vanilla && fs.statSync(cur).mtimeMs > fs.statSync(orig).mtimeMs) {
        fs.copyFileSync(cur, orig);
        return { path: orig, fresh: true, from: 'app.asar', warning: '检测到游戏已更新，已按新版本重建原版快照。' };
      }
    } catch (e) { /* 探测失败就沿用旧快照 */ }
    return { path: orig, fresh: false, warning: '' };
  }

  const cands = ['app.asar.orig.bak', 'app.asar.bak'].map((n) => path.join(res, n)).filter((p) => fs.existsSync(p));
  let pick = null, dirty = false;
  for (const c of cands) {
    try {
      if (!hasZh(readHeader(c))) { pick = c; break; }
    } catch (e) { /* 坏文件跳过 */ }
  }
  if (!pick && cands.length) { pick = cands[0]; dirty = true; }

  if (pick) {
    fs.copyFileSync(pick, orig);
    // 旧版备份（ad-zh 的 .orig.bak / 旧 enable-cdp 的 .bak）内容和快照重复，清掉省 68MB
    if (!dirty) { try { fs.rmSync(pick, { force: true }); } catch (e) { /* 占用中也无妨 */ } }
    return {
      path: orig, fresh: true, from: path.basename(pick),
      warning: dirty ? '旧备份本身已含汉化，已作为基线；之后的「还原英文」可能残留汉化文件。' : ''
    };
  }

  // 没有任何备份：把当前包当基线（若当前包已打过补丁，则基线本身含补丁）
  fs.copyFileSync(cur, orig);
  const curDirty = hasZh(readHeader(cur));
  return {
    path: orig, fresh: true, from: 'app.asar',
    warning: curDirty
      ? '当前包已含汉化，已直接作为基线，下次「还原英文」可能残留汉化文件。'
      : ''
  };
}

// ---------------------------------------------------------------- 文本补丁
function patchMainJs(text, port) {
  let out = text;
  if (out.indexOf(CDP_MARK) !== -1) {
    out = out.replace(new RegExp('^' + CDP_MARK.replace(/[.*+?^${}()|[\]\\/]/g, '\\$&') + '.*(\\r?\\n)?', 'm'), '');
  }
  if (/remote-debugging-port/.test(out)) return { text: out, injected: false };

  const line = CDP_MARK +
    "try{var _adsk=require('electron').app;" +
    "_adsk.commandLine.appendSwitch('remote-debugging-port','" + port + "');" +
    "_adsk.commandLine.appendSwitch('remote-allow-origins','*')}catch(_e){}";
  return { text: line + '\r\n' + out, injected: true };
}

function stripZh(html) {
  return html
    .replace(new RegExp(ZH_BEGIN + '[\\s\\S]*?' + ZH_END.replace(/[.*+?^${}()|[\]\\/]/g, '\\$&'), 'g'), '')
    .replace(/<script[^>]*src="js\/zh\.js"[^>]*><\/script>\s*/gi, '');
}

function patchIndexHtml(html, locale) {
  let out = stripZh(html);

  // <html lang>
  if (/<html[^>]*\slang="[^"]*"/i.test(out)) {
    out = out.replace(/(<html[^>]*\slang=")[^"]*(")/i, '$1' + (locale === 'zh' ? 'zh-CN' : 'en') + '$2');
  } else {
    out = out.replace(/<html([^>]*)>/i, '<html$1 lang="' + (locale === 'zh' ? 'zh-CN' : 'en') + '">');
  }

  // <title>
  const title = locale === 'zh' ? '反物质维度' : 'Antimatter Dimensions';
  if (/<title>[\s\S]*?<\/title>/i.test(out)) out = out.replace(/<title>[\s\S]*?<\/title>/i, '<title>' + title + '</title>');

  if (locale === 'zh') {
    const tag = '\t' + ZH_BEGIN + '<script defer src="js/zh.js"></script>' + ZH_END + '\r\n';
    if (/<\/head>/i.test(out)) out = out.replace(/<\/head>/i, tag + '</head>');
    else if (/<\/body>/i.test(out)) out = out.replace(/<\/body>/i, tag + '</body>');
    else out = out + '\r\n' + tag;
  }
  return out;
}

// ---------------------------------------------------------------- actions
function doStatus(gameDir) {
  const asar = path.join(gameDir, 'resources', 'app.asar');
  const info = readHeader(asar);
  const main = readMainJs(gameDir, info);
  const res = path.join(gameDir, 'resources');
  return {
    ok: true,
    action: 'status',
    gameDir,
    asar,
    bytes: fs.statSync(asar).size,
    entries: listFiles(info.header).length,
    zh: hasZh(info),
    cdp: /remote-debugging-port/.test(main),
    port: cdpPortOf(main),
    orig: fs.existsSync(path.join(res, 'app.asar.orig')),
    legacy: ['app.asar.orig.bak', 'app.asar.bak'].filter((n) => fs.existsSync(path.join(res, n)))
  };
}

function doInstall(gameDir, locale, port) {
  if (locale === 'zh' && !fs.existsSync(ZH_SRC)) throw new Error('缺少 assets/zh.js，无法汉化');
  const res = path.join(gameDir, 'resources');
  const asar = path.join(res, 'app.asar');
  const o = ensureOrig(gameDir);
  const info = readHeader(o.path);

  const overrides = new Map();
  const drop = new Set(['AppFiles/js/zh.js']);  // 基线里若有汉化文件，先摘掉再按需加回

  const mainBuf = readEntry(o.path, info, 'main.js');
  if (!mainBuf) throw new Error('基线包里没有 main.js，文件可能已损坏');
  const mainPatched = patchMainJs(mainBuf.toString('utf8'), port);
  if (mainPatched.injected) overrides.set('main.js', Buffer.from(mainPatched.text, 'utf8'));

  const htmlBuf = readEntry(o.path, info, 'AppFiles/index.html');
  if (!htmlBuf) throw new Error('基线包里没有 AppFiles/index.html');
  const htmlOut = patchIndexHtml(htmlBuf.toString('utf8'), locale);
  if (htmlOut !== htmlBuf.toString('utf8')) overrides.set('AppFiles/index.html', Buffer.from(htmlOut, 'utf8'));

  if (locale === 'zh') overrides.set('AppFiles/js/zh.js', fs.readFileSync(ZH_SRC));

  assertWritable(asar);
  const tmpOut = path.join(res, 'app.asar.new');
  const stat = repack(o.path, info, tmpOut, overrides, drop);
  replaceAsar(tmpOut, asar);

  return {
    ok: true,
    action: 'install',
    locale,
    gameDir,
    asar,
    cdp: true,
    port,
    zh: locale === 'zh',
    files: stat.files,
    bytes: fs.statSync(asar).size,
    orig: o.path,
    origFresh: o.fresh,
    origFrom: o.from || '',
    warning: o.warning || ''
  };
}

function doRestore(gameDir) {
  const res = path.join(gameDir, 'resources');
  const asar = path.join(res, 'app.asar');
  const o = ensureOrig(gameDir);
  if (!o.fresh && !fs.existsSync(o.path)) throw new Error('没有原版快照，无法还原');
  assertWritable(asar);
  fs.copyFileSync(o.path, asar + '.new');
  replaceAsar(asar + '.new', asar);
  return { ok: true, action: 'restore', gameDir, asar, orig: o.path, warning: o.warning || '' };
}

// ---------------------------------------------------------------- main
function main() {
  const args = parseArgs(process.argv.slice(2));
  const action = (args._[0] || 'status').toLowerCase();
  let out;
  try {
    const gameDir = resolveGameDir(args.game);
    if (action === 'status') out = doStatus(gameDir);
    else if (action === 'install') {
      const locale = args.locale === 'en' ? 'en' : 'zh';
      const port = parseInt(args.port, 10) || 9333;
      out = doInstall(gameDir, locale, port);
    } else if (action === 'restore') out = doRestore(gameDir);
    else throw new Error('未知动作：' + action);
  } catch (e) {
    out = { ok: false, action, error: String(e && e.message ? e.message : e) };
    process.stdout.write(JSON.stringify(out) + '\n');
    process.exit(1);
  }
  process.stdout.write(JSON.stringify(out) + '\n');
}

main();

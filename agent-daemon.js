// AD assistant daemon v2: CDP bridge + control/status files + save backup/restore.
const fs = require('fs');
const path = require('path');
const { connect } = require('./cdp');

const DIR = __dirname;
const CONTROL = path.join(DIR, 'control.json');
const STATUS = path.join(DIR, 'status.json');
const LOG_DIR = path.join(DIR, 'logs');
const LOGF = path.join(LOG_DIR, 'agent.log');
const BACKUP_DIR = path.join(DIR, 'backups');
const LOCK = path.join(DIR, 'daemon.lock');
const MAX_LOG_BYTES = 512 * 1024;
const MAX_BACKUPS = 20;

fs.mkdirSync(LOG_DIR, { recursive: true });
fs.mkdirSync(BACKUP_DIR, { recursive: true });

// single instance: a second daemon exits instead of fighting over status.json
try {
  if (fs.existsSync(LOCK)) {
    const pid = parseInt(fs.readFileSync(LOCK, 'utf8'), 10);
    if (pid) {
      try { process.kill(pid, 0); process.exit(0); } catch (e) {}
    }
  }
  fs.writeFileSync(LOCK, String(process.pid));
} catch (e) {}
function cleanup() { try { if (fs.readFileSync(LOCK, 'utf8').trim() === String(process.pid)) fs.unlinkSync(LOCK); } catch (e) {} }
process.on('exit', cleanup);
process.on('SIGINT', () => { cleanup(); process.exit(0); });
process.on('SIGTERM', () => { cleanup(); process.exit(0); });
process.on('unhandledRejection', e => { try { log('unhandledRejection: ' + (e && e.message ? e.message : e)); } catch (_) {} });


const DEFAULTS = { auto: true, buy: true, boost: true, galaxy: true, sacrifice: true, crunch: false, interval: 400, order: 'high', priority: 'galaxy', sacThreshold: 1.8, abMode: 'on', chKind: 'normal', chId: 1, chAction: 'start', boostLimit: 0, galaxyLimit: 0, autoTickspeed: true, saveMode: false, saveFactor: 3, cmd: '', cmdId: 0 };

function readControl() {
  try { return Object.assign({}, DEFAULTS, JSON.parse(fs.readFileSync(CONTROL, 'utf8'))); }
  catch (e) { return Object.assign({}, DEFAULTS); }
}
function writeStatus(s) {
  try {
    const tmp = STATUS + '.tmp';
    fs.writeFileSync(tmp, JSON.stringify(s));
    fs.renameSync(tmp, STATUS); // atomic: panel never reads a half-written file
  } catch (e) {}
}

let logLines = [];
function log(line) {
  const s = `[${new Date().toLocaleTimeString('zh-CN', { hour12: false })}] ${line}`;
  logLines.push(s);
  if (logLines.length > 200) logLines = logLines.slice(-200);
  try {
    const st = fs.statSync(LOGF);
    if (st.size > MAX_LOG_BYTES) {
      try { fs.renameSync(LOGF, LOGF + '.1'); } catch (e) { fs.writeFileSync(LOGF, ''); }
    }
  } catch (e) {}
  try { fs.appendFileSync(LOGF, s + '\n'); } catch (e) {}
}

const STATE = `(() => {
  const d = i => AntimatterDimension(i);
  const dims = [];
  for (let i = 1; i <= 8; i++) { try { const x = d(i); dims.push({ t: i, a: x.amount.toString(), c: x.cost.toString() }); } catch (e) { dims.push({ t: i, a: '0', c: '0' }); } }
  let req = null;
  try {
    req = {
      tier: DimBoost.requirement.tier,
      amount: DimBoost.requirement.amount,
      have: Number(d(DimBoost.requirement.tier).totalAmount.toString()),
      ok: DimBoost.requirement.isSatisfied,
      cost: d(DimBoost.requirement.tier).cost.toString()
    };
  } catch (e) {}
  return JSON.stringify({
    am: player.antimatter.toString(),
    rate: (() => { try { return AntimatterDimension(1).productionPerSecond.toString(); } catch (e) { return '0'; } })(),
    dims, boosts: player.dimensionBoosts, galaxies: player.galaxies,
    ip: player.infinityPoints.toString(), infinities: player.infinities, req,
    canBoost: (() => { try { return !!(DimBoost.canBeBought && DimBoost.requirement.isSatisfied); } catch (e) { return false; } })(),
    canGalaxy: (() => { try { return !!(Galaxy.canBeBought && Galaxy.requirement.isSatisfied); } catch (e) { return false; } })(),
    canSac: (() => { try { return Sacrifice.canSacrifice === true; } catch (e) { return false; } })(),
    canCrunch: (() => { try { return Player.canCrunch === true; } catch (e) { return false; } })(),
    challenge: (() => { try { return { normal: player.challenge.normal.current, infinity: player.challenge.infinity.current }; } catch (e) { return { normal: 0, infinity: 0 }; } })(),
    chN: (() => { const o = []; for (let i = 1; i <= 12; i++) { try { const x = NormalChallenge(i); o.push({ u: !!x.isUnlocked, c: !!x.isCompleted }); } catch (e) { o.push({ u: false, c: false }); } } return o; })(),
    chI: (() => { const o = []; for (let i = 1; i <= 8; i++) { try { const x = InfinityChallenge(i); o.push({ u: !!x.isUnlocked, c: !!x.isCompleted }); } catch (e) { o.push({ u: false, c: false }); } } return o; })(),
    ach: (() => {
      const now = Date.now();
      if (!window.__adAch || now - (window.__adAchT || 0) > 5000) {
        const out = [];
        try {
          for (const a of Achievements.all) {
            if (!a.isUnlocked) { out.push({ id: a.id, name: a.config.name, desc: String(a.config.description || '') }); if (out.length >= 8) break; }
          }
        } catch (e) {}
        window.__adAch = out; window.__adAchT = now;
      }
      return window.__adAch;
    })()
  });
})()`;

function stepExpr(c) {
  const p = {
    prio: c.priority === 'boost' ? 'boost' : 'galaxy',
    sac: Number(c.sacThreshold) || 1.8,
    bl: Number(c.boostLimit) || 0,
    gl: Number(c.galaxyLimit) || 0,
    ticks: c.autoTickspeed !== false,
    b: c.boost !== false,
    g: c.galaxy !== false,
    save: !!c.saveMode,
    sf: Number(c.saveFactor) || 3
  };
  const buyNormal = (c.order === 'low'
    ? `for (let t = 1; t <= 8; t++) { try { buyMaxDimension(t); } catch (e) {} }`
    : `for (let t = 8; t >= 1; t--) { try { buyMaxDimension(t); } catch (e) {} }`)
    + `
    for (let t = 8; t >= 1; t--) {
      try { const d = AntimatterDimension(t); let g = 0; while (g++ < 25 && d.isAffordable && player.antimatter.gt(0)) buyOneDimension(t); } catch (e) {}
    }
    ${p.ticks ? `try { buyMaxTickSpeed(); } catch (e) {}` : ''}`;

  return `(function(){
    const out = {};
    const P = ${JSON.stringify(p)};
    let canBoost = false, canGal = false;
    try { canBoost = !!(DimBoost.canBeBought && DimBoost.requirement.isSatisfied && (P.b && (P.bl <= 0 || player.dimensionBoosts < P.bl))); } catch (e) {}
    try { canGal = !!(Galaxy.canBeBought && Galaxy.requirement.isSatisfied && (P.g && (P.gl <= 0 || player.galaxies < P.gl))); } catch (e) {}
    ${c.crunch ? `if (Player.canCrunch) { bigCrunchResetRequest(true); out.crunch = 1; return JSON.stringify(out); }` : ''}
    const doBoost = () => { requestDimensionBoost(false); out.boost = 1; };
    const doGal = () => { requestGalaxyReset(false); out.galaxy = 1; };
    if (P.prio === 'galaxy') { if (canGal) { doGal(); return JSON.stringify(out); } if (canBoost) { doBoost(); return JSON.stringify(out); } }
    else { if (canBoost) { doBoost(); return JSON.stringify(out); } if (canGal) { doGal(); return JSON.stringify(out); } }
    // sacrifice: never right before a reset, and only above the configured multiplier
    if (${c.sacrifice ? 'true' : 'false'}) {
      try {
        const gain = Number(Sacrifice.nextBoost.toString());
        if (!canBoost && !canGal && Sacrifice.canSacrifice && gain >= P.sac) { sacrificeReset(); out.sacrifice = 1; return JSON.stringify(out); }
      } catch (e) {}
    }
    if (${c.buy ? 'true' : 'false'}) {
      let saveNow = false;
      if (P.save) {
        try {
          const req = DimBoost.requirement;
          if (req && !req.isSatisfied) {
            const left = Math.max(0, req.amount - Number(AntimatterDimension(req.tier).totalAmount.toString()));
            const cost = Number(AntimatterDimension(req.tier).cost.toString()) * left;
            if (cost > 0 && cost <= Number(player.antimatter.toString()) * P.sf) saveNow = true;
          }
        } catch (e) {}
      }
      if (saveNow) {
        try { buyMaxDimension(DimBoost.requirement.tier); } catch (e) {}
      } else {
        ${buyNormal}
      }
      out.buy = saveNow ? 'save' : 1;
    }
    return JSON.stringify(out);
  })()`;
}

let conn = null;
let connected = false;
let lastLog = 0;
let lastCmd = (function(){ try { return (JSON.parse(fs.readFileSync(CONTROL,'utf8')).cmdId || 0); } catch(e) { return 0; } })();
let cmdResult = null;
let failCount = 0;

async function ensureConn() {
  if (conn && connected) return conn;
  try {
    conn = await connect();
    connected = true;
    log('已连接游戏');
  } catch (e) {
    connected = false; conn = null; throw e;
  }
  return conn;
}

function fmt(v) {
  const n = Number(v);
  if (!isFinite(n)) return String(v);
  if (n < 1e4) return n.toFixed(0);
  const e = Math.floor(Math.log10(n));
  return (n / Math.pow(10, e)).toFixed(2) + 'e' + e;
}

function etaText(sec) {
  if (!isFinite(sec) || sec <= 0) return '';
  if (sec < 60) return Math.ceil(sec) + ' 秒';
  if (sec < 3600) return Math.ceil(sec / 60) + ' 分钟';
  if (sec < 86400) return (sec / 3600).toFixed(1) + ' 小时';
  return (sec / 86400).toFixed(1) + ' 天';
}

function buildAdvice(s) {
  if (s.canCrunch) return '可以大坍缩，拿无限点数';
  if (s.canGalaxy) return '可以买反物质星系';
  if (s.canBoost) return '可以维度提升，立刻买';
  if (s.canSac) return '献祭倍率够了，可以献祭';
  if (s.req && !s.req.ok) {
    const left = s.req.amount - s.req.have;
    return `攒第 ${s.req.tier} 维度：还差 ${left} 个`;
  }
  return '继续买维度，等提升';
}

async function doCommand(conn, cmd, ctl) {
  if (cmd === 'backup') {
    const save = await conn.evaluate('GameStorage.exportModifiedSave()');
    if (!save || typeof save !== 'string') throw new Error('导出失败');
    fs.mkdirSync(BACKUP_DIR, { recursive: true });
    const ts = new Date().toISOString().replace(/[:.]/g, '-').slice(0, 19);
    const file = path.join(BACKUP_DIR, `ad-save-${ts}.txt`);
    fs.writeFileSync(file, save, 'utf8');
    // retention: keep the newest MAX_BACKUPS files only
    try {
      const all = fs.readdirSync(BACKUP_DIR).filter(f => f.endsWith('.txt')).sort();
      while (all.length > MAX_BACKUPS) {
        const old = all.shift();
        try { fs.unlinkSync(path.join(BACKUP_DIR, old)); } catch (e) {}
      }
    } catch (e) {}
    log('已备份存档 ' + path.basename(file));
    return { ok: true, msg: '已备份：' + path.basename(file) };
  }
  if (cmd === 'restore') {
    if (!fs.existsSync(BACKUP_DIR)) throw new Error('还没有备份');
    const files = fs.readdirSync(BACKUP_DIR).filter(f => f.endsWith('.txt')).sort();
    if (!files.length) throw new Error('还没有备份');
    const latest = files[files.length - 1];
    const data = fs.readFileSync(path.join(BACKUP_DIR, latest), 'utf8');
    await conn.evaluate(`GameStorage.import(${JSON.stringify(data)})`);
    log('已恢复备份 ' + latest);
    return { ok: true, msg: '已恢复：' + latest };
  }
  if (cmd === 'clean') {
    let removed = 0;
    try {
      const all = fs.readdirSync(BACKUP_DIR).filter(f => f.endsWith('.txt')).sort();
      while (all.length > 10) {
        const old = all.shift();
        try { fs.unlinkSync(path.join(BACKUP_DIR, old)); removed++; } catch (e) {}
      }
    } catch (e) {}
    try { fs.writeFileSync(LOGF, ''); } catch (e) {}
    try { fs.unlinkSync(STATUS + '.tmp'); } catch (e) {}
    logLines = [];
    log(`已清理缓存（删除 ${removed} 份旧备份，日志已清空）`);
    return { ok: true, msg: `已清理：删除 ${removed} 份旧备份并清空日志` };
  }
  if (cmd === 'autobuyers') {
    if (ctl.abMode === 'tune') {
      const r = await conn.evaluate(`(() => {
        const A = player.auto;
        A.autobuyersOn = true;
        let n = 0;
        try {
          A.antimatterDims.all.forEach(d => {
            d.isActive = true;
            d.mode = AUTOBUYER_MODE.BUY_MAX;
            d.bulk = 1e9;
            if (d.interval > 100) d.interval = 100;
            n++;
          });
        } catch (e) {}
        try { A.tickspeed.isActive = true; A.tickspeed.mode = AUTOBUYER_MODE.BUY_MAX; if (A.tickspeed.interval > 100) A.tickspeed.interval = 100; } catch (e) {}
        try { A.dimBoost.isActive = true; A.dimBoost.limitDimBoosts = false; A.dimBoost.buyMaxInterval = 0; } catch (e) {}
        try { A.galaxy.isActive = true; A.galaxy.limitGalaxies = false; A.galaxy.buyMax = true; A.galaxy.buyMaxInterval = 0; } catch (e) {}
        try { A.bigCrunch.isActive = true; } catch (e) {}
        return n;
      })()`);
      log('已优化自动购买器：' + r + ' 个维度设为购买最大');
      return { ok: true, msg: '已优化 ' + r + ' 个维度自动购买器' };
    }
    await conn.evaluate('(() => { try { player.auto.autobuyersOn = true; } catch (e) {} return true; })()');
    log('已开启全部自动购买器');
    return { ok: true, msg: '已开启全部自动购买器' };
  }
  if (cmd === 'challenge') {
    const kind = ctl.chKind === 'infinity' ? 'infinity' : 'normal';
    const id = Math.max(1, Number(ctl.chId) || 1);
    const cls = kind === 'infinity' ? 'InfinityChallenge' : 'NormalChallenge';
    if (ctl.chAction === 'exit') {
      const expr = `(() => {
        const cur = player.challenge.normal.current || player.challenge.infinity.current || 0;
        const C = player.challenge.normal.current ? NormalChallenge : InfinityChallenge;
        if (!cur) return 'none';
        const x = C(cur);
        if (!x || !x.isRunning) return 'none';
        x.exit();
        return 'exited:' + cur;
      })()`;
      const r = await conn.evaluate(expr);
      log('退出挑战 -> ' + r);
      return { ok: true, msg: '退出挑战：' + r };
    }
    const expr = `(() => {
      const x = ${cls}(${id});
      if (!x) return 'missing';
      if (!x.isUnlocked) return 'locked';
      if (x.isRunning) return 'running';
      x.start();
      return 'started';
    })()`;
    const r = await conn.evaluate(expr);
    log('进入挑战 ' + kind + ' ' + id + ' -> ' + r);
    return { ok: r === 'started', msg: '挑战 ' + id + '：' + r };
  }
  if (cmd === 'reload') {
    await conn.evaluate('location.reload()');
    return { ok: true, msg: '已刷新页面' };
  }
  return { ok: false, msg: '未知命令' };
}

async function tick() {
  const c = readControl();
  let st = { ts: Date.now(), connected: false, auto: c.auto, am: '0', rate: '0', boosts: 0, galaxies: 0, req: null, advice: '', eta: '', cmdResult: cmdResult, log: logLines.slice(-30) };
  try {
    const cc = await ensureConn();
    const s = JSON.parse(await cc.evaluate(STATE));
    st = Object.assign(st, { connected: true, am: s.am, rate: s.rate, boosts: s.boosts, galaxies: s.galaxies, req: s.req,
      canBoost: s.canBoost, canGalaxy: s.canGalaxy, canSac: s.canSac, canCrunch: s.canCrunch, dims: s.dims });
    st.challenge = s.challenge; st.chN = s.chN; st.chI = s.chI; st.ach = s.ach;
    st.advice = buildAdvice(s);
    failCount = 0;

    if (s.req && !s.req.ok) {
      const left = Math.max(0, s.req.amount - s.req.have);
      const cost = Number(s.req.cost);
      const rate = Number(s.rate);
      if (left > 0 && isFinite(cost)) {
        st.needCost = fmt(cost * left);
        if (rate > 0) {
          const sec = cost * left / rate;
          if (sec < 259200) st.eta = etaText(sec);
        }
      }
    }

    if (c.cmd && c.cmdId && c.cmdId !== lastCmd) {
      lastCmd = c.cmdId;
      try {
        cmdResult = Object.assign({ id: c.cmdId }, await doCommand(cc, c.cmd, c));
      } catch (e) {
        cmdResult = { id: c.cmdId, ok: false, msg: e.message };
        log('命令失败: ' + e.message);
      }
      st.cmdResult = cmdResult;
    }

    if (c.auto) {
      const r = JSON.parse(await cc.evaluate(stepExpr(c)));
      st.action = Object.keys(r).join(',');
      const now = Date.now();
      if ((st.action && st.action !== 'buy') || now - lastLog > 30000) {
        lastLog = now;
        const ds = (s.dims || []).filter(x => Number(x.a) >= 1).slice(0, 6).map(x => `D${x.t}:${fmt(x.a)}`).join(' ');
        log(`AM ${fmt(s.am)} (+${fmt(s.rate)}/s) 提升:${s.boosts} 星系:${s.galaxies} ${ds} -> ${st.action}`);
      }
    }
  } catch (e) {
    connected = false;
    try { if (conn) conn.close(); } catch (_) {}
    conn = null;
    failCount++;
    st.error = e.message;
  }
  st.log = logLines.slice(-30);
  writeStatus(st);
  // reconnect backoff: 500ms -> max 10s, so a closed game does not burn CPU
  const base = Math.max(150, Math.min(5000, c.interval || 400));
  const delay = connected ? base : Math.min(10000, base * Math.pow(2, Math.min(5, failCount)));
  setTimeout(tick, delay);
}

log('守护进程启动');
tick();

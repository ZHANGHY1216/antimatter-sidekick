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


const DEFAULTS = {
  auto: true, buy: true, boost: true, galaxy: true, sacrifice: true, crunch: false,
  interval: 400, order: 'high', priority: 'galaxy', sacThreshold: 1.8, abMode: 'on',
  chKind: 'normal', chId: 1, chAction: 'start', boostLimit: 0, galaxyLimit: 0,
  autoTickspeed: true, saveMode: false, saveFactor: 3, cmd: '', cmdId: 0,
  // 无限阶段：无限升级 / 无限维度 / 断无限 / 大坍缩策略 / 自动购买器升级
  infBuy: true, idBuy: true, autoBreak: true,
  crunchMode: '', crunchRatio: 1, crunchTarget: 0, crunchMaxMin: 15,
  abAuto: true, abCap: 100, bupAuto: true
};

function readControl() {
  let c;
  try { c = Object.assign({}, DEFAULTS, JSON.parse(fs.readFileSync(CONTROL, 'utf8'))); }
  catch (e) { c = Object.assign({}, DEFAULTS); }
  // 旧面板只写 crunch 布尔值：true -> 智能策略，false -> 关闭
  if (!c.crunchMode) c.crunchMode = c.crunch ? 'smart' : 'off';
  return c;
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
    maxAM: (() => { try { return player.records.thisInfinity.maxAM.toString(); } catch (e) { return '0'; } })(),
    etMaxAM: (() => { try { return player.records.thisEternity.maxAM.toString(); } catch (e) { return '0'; } })(),
    icNext: (() => {
      try {
        for (let i = 1; i <= 8; i++) {
          const c = InfinityChallenge(i);
          if (!c.isCompleted) return { i, need: c.unlockAM.toString(), un: !!c.isUnlocked };
        }
      } catch (e) {}
      return null;
    })(),
    idUn: (() => { try { return !!InfinityDimension(1).isUnlocked; } catch (e) { return false; } })(),
    ipGain: (() => { try { return gainedInfinityPoints().toString(); } catch (e) { return '0'; } })(),
    broken: (() => { try { return !!player.break; } catch (e) { return false; } })(),
    canBreak: (() => { try { return !player.break && !!Autobuyer.bigCrunch.hasMaxedInterval; } catch (e) { return false; } })(),
    c12: (() => { try { return !!NormalChallenge(12).isCompleted; } catch (e) { return false; } })(),
    bc: (() => {
      try {
        const bc = Autobuyer.bigCrunch;
        return { unlocked: !!bc.isUnlocked, interval: bc.data.interval, cost: String(bc.data.cost), maxed: !!bc.hasMaxedInterval };
      } catch (e) { return null; }
    })(),
    ups: (() => {
      const o = [];
      try {
        for (const u of InfinityUpgrade.all) {
          if (u.isBought) continue;
          let reqOk = true;
          try { const f = u._config && u._config.checkRequirement; reqOk = f ? !!f() : true; } catch (e) { reqOk = true; }
          o.push({ id: u.id, cost: String(u.cost), can: !!u.canBeBought, req: reqOk });
        }
      } catch (e) {}
      return o;
    })(),
    ids: (() => {
      const o = [];
      for (let i = 1; i <= 8; i++) {
        try { const d = InfinityDimension(i); o.push({ i, a: d.amount.toString(), c: d.cost.toString(), ok: !!d.isAvailableForPurchase }); }
        catch (e) { o.push({ i, a: '0', c: '0', ok: false }); }
      }
      return o;
    })(),
    abs: (() => {
      const o = [];
      try {
        for (const a of Autobuyers.all) {
          try {
            const name = String(a.name || '');
            if (!a.isUnlocked || a.hasMaxedInterval) continue;
            const cost = Number(a.cost.toString());
            if (!isFinite(cost)) continue;
            o.push({ name, cost, interval: Number(a.data.interval) || 0 });
          } catch (e) {}
        }
      } catch (e) {}
      return o;
    })(),
    bups: (() => {
      const o = [];
      try {
        for (const u of BreakInfinityUpgrade.all) {
          try {
            if (u.isBought) continue;
            o.push({ id: String(u.id), cost: String(u.cost), can: !!u.canBeBought });
          } catch (e) {}
        }
      } catch (e) {}
      return o;
    })(),
    run: (() => {
      try {
        const r = player.records.recentInfinities || [];
        let ip = 0, ms = 0, n = 0;
        for (const x of r) {
          const t = Number(x[1] || 0);
          const v = Number(String(x[2] == null ? 0 : x[2]));
          if (t > 0 && isFinite(v)) { ms += t; ip += v; n++; }
        }
        return { n, ip, ms };
      } catch (e) { return null; }
    })(),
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

// 无限升级的性价比顺序：先便宜的维度/倍率，再贵的时间/被动，最后是跳过重置类便利升级
const INF_UP_ORDER = [
  'timeMult', '18Mult', '27Mult', '36Mult', '45Mult', 'dimMult', 'resetBoost',
  'galaxyBoost', 'timeMult2', 'unspentBonus', 'resetMult', 'passiveGen',
  'skipReset1', 'skipReset2', 'skipReset3', 'skipResetGalaxy', 'ipMult', 'ipOffline'
];

// 断无限升级（Break Infinity Upgrades）的性价比顺序：
// 先维度倍率与成本缩放（直接推高每轮深度），再被动收益/星系，最后纯便利
const BUP_ORDER = [
  'totalMult', 'currentMult', 'infinitiedMult', 'achievementMult', '0', '1',
  'challengeMult', '2', 'infinitiedGeneration', 'postGalaxy', 'autobuyMaxDimboosts', 'autoBuyerUpgrade'
];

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

  const mode = ['off', 'smart', 'always', 'target'].indexOf(c.crunchMode) >= 0 ? c.crunchMode : 'smart';

  return `(function(){
    const out = {};
    const P = ${JSON.stringify(p)};
    const M = ${JSON.stringify(mode)};
    const INF = ${c.infBuy !== false ? 'true' : 'false'};
    const IDB = ${c.idBuy !== false ? 'true' : 'false'};
    const BRK = ${c.autoBreak !== false ? 'true' : 'false'};
    const CRR = ${Number(c.crunchRatio) > 0 ? Number(c.crunchRatio) : 1};
    const CRT = ${Number(c.crunchTarget) > 0 ? Number(c.crunchTarget) : 0};
    const ABA = ${c.abAuto !== false ? 'true' : 'false'};
    const ABC = ${Number(c.abCap) > 0 ? Number(c.abCap) : 100};
    const BUP = ${c.bupAuto !== false ? 'true' : 'false'};
    const BUP_ORDER = ${JSON.stringify(BUP_ORDER)};
    const FC = ${c.__forceCrunch ? 'true' : 'false'};
    const UP_ORDER = ${JSON.stringify(INF_UP_ORDER)};
    let canBoost = false, canGal = false;
    try { canBoost = !!(DimBoost.canBeBought && DimBoost.requirement.isSatisfied && (P.b && (P.bl <= 0 || player.dimensionBoosts < P.bl))); } catch (e) {}
    try { canGal = !!(Galaxy.canBeBought && Galaxy.requirement.isSatisfied && (P.g && (P.gl <= 0 || player.galaxies < P.gl))); } catch (e) {}

    // ---- 大坍缩决策 ----
    // 未断无限：每次坍缩收益固定，能坍就坍；断无限后：收益 ≥ max(目标, 现有 IP × 倍数) 才坍
    // 深推兜底：这一轮拖太久（默认 15 分钟）还没达标也强制坍缩，避免卡死
    if (M !== 'off') {
      try {
        if (Player.canCrunch) {
          const gain = Number(gainedInfinityPoints().toString());
          let go = false;
          if (!player.break) go = true;
          else if (M === 'always') go = true;
          else {
            const ipNow = Number(player.infinityPoints.toString()) || 0;
            go = gain >= Math.max(CRT, ipNow * CRR, 1);
          }
          if (!go && FC) go = true;
          if (go) { bigCrunchResetRequest(true); out.crunch = 1; return JSON.stringify(out); }
        }
      } catch (e) {}
    }

    // ---- 无限升级：按性价比顺序买当前买得起的 ----
    // 断无限前只压后纯离线的 ipOffline（1000 IP），其余照买；skipReset 链买到 16 个升级会解锁成就 41 → ipMult
    const HOLD_QOL = BRK && !player.break;
    if (INF) {
      let bought = 0;
      try {
        for (const key of UP_ORDER) {
          if (HOLD_QOL && key === 'ipOffline') continue;
          let u = null;
          try { u = InfinityUpgrade.all.find(x => x.id === key); } catch (e) { continue; }
          if (!u || u.isBought) continue;
          try { if (u.canBeBought) { u.purchase(); bought++; } } catch (e) {}
        }
      } catch (e) {}
      if (bought) out.up = bought;
    }

    // ---- 断无限升级：按性价比顺序买（断无限后才存在，价格 1e4 起） ----
    if (BUP) {
      let n = 0;
      try {
        for (const key of BUP_ORDER) {
          let u = null;
          try { u = BreakInfinityUpgrade.all.find(x => String(x.id) === key); } catch (e) { continue; }
          if (!u || u.isBought) continue;
          try { if (u.canBeBought) { u.purchase(); n++; } } catch (e) {}
        }
      } catch (e) {}
      if (n) out.bup = n;
    }

    // ---- 自动购买器升级（游戏「自动化」页的间隔升级）：最便宜优先，每轮最多 2 档 ----
    // 双保险：单档价格 ≤ 配置上限（默认 100 IP），且 ≤ 当前 IP 的 25%，避免把攒着买升级/断无限的钱吃掉
    if (ABA) {
      try {
        const ipNow = Number(player.infinityPoints.toString());
        // 断无限前只买最便宜的那几档（≤ 8 IP），把 IP 留给升级和断无限
        const capNow = player.break ? ABC : Math.min(ABC, 8);
        let budget = Math.min(ipNow * 0.25, capNow);
        const cand = [];
        for (const a of Autobuyers.all) {
          try {
            if (!a.isUnlocked || a.hasMaxedInterval) continue;
            // 大坍缩购买器的间隔由「自动断无限」负责，避免两边抢 IP
            if (BRK && a.name === 'Infinity') continue;
            const cost = Number(a.cost.toString());
            if (!isFinite(cost) || cost > budget || cost > capNow) continue;
            cand.push({ a, cost });
          } catch (e) {}
        }
        cand.sort((x, y) => x.cost - y.cost);
        let n = 0;
        for (const it of cand) {
          if (n >= 2) break;
          it.a.upgradeInterval();
          budget -= it.cost;
          n++;
        }
        if (n) out.ab = n;
      } catch (e) {}
    }

    // ---- 断无限：大坍缩自动购买器解锁后，用 IP 把间隔压到 100ms（每档 ×0.6、花费翻倍），满级即断 ----
    // 但买间隔不涨收入：下一档 IP 倍率还便宜（≤ 2e4）时，先把钱留给 ipMult（每买一次 IP 收益 ×2）
    if (BRK) {
      try {
        const bc = Autobuyer.bigCrunch;
        if (!player.break) {
          let allowBc = true;
          try {
            const um = InfinityUpgrade.all.find(x => x.id === 'ipMult');
            if (um && !um.isBought && Number(um.cost.toString()) <= 20000) allowBc = false;
          } catch (e) {}
          if (bc.hasMaxedInterval) { breakInfinity(); out.brk = 1; }
          else if (allowBc && bc.canBeUpgraded) bc.upgradeInterval();
        }
      } catch (e) {}
    }

    // ---- 无限维度：开一档买满一档（IP 充足时） ----
    if (IDB) {
      let bought = 0;
      try {
        for (let i = 8; i >= 1; i--) {
          try { const d = InfinityDimension(i); if (d.isAvailableForPurchase) { d.buyMax(); bought++; } } catch (e) {}
        }
      } catch (e) {}
      if (bought) out.id = bought;
    }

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
let lastErrLog = 0;
let lastCrunchTs = Date.now();
let lastInfCount = null;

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

const UP_LABEL = {
  timeMult: '时间倍率（D1 按游戏时长加成）',
  '18Mult': 'D1/D8 按无限次数加成',
  '27Mult': 'D2/D7 按无限次数加成',
  '36Mult': 'D3/D6 按无限次数加成',
  '45Mult': 'D4/D5 按无限次数加成',
  resetBoost: '维度提升更强',
  dimMult: '维度倍率升级',
  galaxyBoost: '星系强度 ×2',
  timeMult2: '本轮无限时间倍率',
  unspentBonus: '未花 IP 加成 D1',
  resetMult: '维度提升倍率提升',
  passiveGen: '被动生成',
  skipReset1: '跳过重置 1',
  skipReset2: '跳过重置 2',
  skipReset3: '跳过重置 3',
  skipResetGalaxy: '跳过重置（星系）',
  ipOffline: '离线 IP',
  ipMult: 'IP 倍率'
};

function upLabel(id) { return UP_LABEL[id] || id; }

/** 下一个该买的无限升级（按优先级顺序、且已满足解锁条件的第一个未购买项） */
function nextUpgrade(ups, holdQol) {
  if (!ups || !ups.length) return null;
  const byId = {};
  for (const u of ups) byId[u.id] = u;
  for (const id of INF_UP_ORDER) {
    if (holdQol && id === 'ipOffline') continue;
    const u = byId[id];
    if (u && u.req !== false) return { id, label: upLabel(id), cost: u.cost };
  }
  return null;
}

/** 下一个该买的断无限升级（按性价比顺序里的第一个未购买项） */
const BUP_LABEL = {
  totalMult: '总反物质倍率',
  currentMult: '当前反物质倍率',
  infinitiedMult: '无限次数倍率',
  achievementMult: '成就倍率',
  '0': '计数频率成本缩放',
  '1': '维度成本缩放',
  '2': '被动 IP/分钟',
  challengeMult: '挑战倍率',
  infinitiedGeneration: '被动无限',
  postGalaxy: '星系 +50%',
  autobuyMaxDimboosts: '提升买最大',
  autoBuyerUpgrade: '自动购买器加速'
};

function nextBreakUp(list) {
  if (!list || !list.length) return null;
  const byId = {};
  for (const u of list) byId[u.id] = u;
  for (const id of BUP_ORDER) if (byId[id]) return { id, label: BUP_LABEL[id] || id, cost: byId[id].cost };
  return { id: list[0].id, label: BUP_LABEL[list[0].id] || list[0].id, cost: list[0].cost };
}

function buildAdvice(s, c) {
  const ipTxt = fmt(s.ip || '0');
  const gainTxt = fmt(s.ipGain || '0');
  const broken = !!s.broken;
  let adv;
  if (s.canBreak) adv = '自动购买器已满级，可以「断无限」了';
  else if (s.canCrunch) {
    if (!broken) adv = `可以大坍缩：+${gainTxt} IP`;
    else {
      const need = Math.max(Number(c && c.crunchTarget) || 0, (Number(s.ip) || 0) * (Number(c && c.crunchRatio) || 1), 1);
      adv = (Number(s.ipGain) || 0) >= need
        ? `可以大坍缩：+${gainTxt} IP（现有 ${ipTxt}）`
        : `深推中：+${gainTxt}，涨到 ${fmt(need)} 再坍`;
    }
  }
  else {
    // 无限升级与断无限升级里挑更便宜的那个先买
    let nu = s.nextUp;
    const nb = s.nextBup;
    if (nb && (!nu || Number(nb.cost) < Number(nu.cost))) nu = nb;
    if (nu && s.infinitied > 0) {
      const cost = fmt(nu.cost);
      const kind = (s.nextBup && nu === s.nextBup) ? '断无限升级' : '无限升级';
      if (Number(s.ip) >= Number(nu.cost)) adv = `买${kind}：${nu.label}（${cost} IP）`;
      else if (c && c.crunchMode !== 'off' && broken) adv = `攒 IP 到大坍缩线：下一个${kind} ${nu.label} 需 ${cost} IP`;
      else adv = `攒 IP：${nu.label} 需 ${cost} IP（现有 ${ipTxt}）`;
    } else if (s.canGalaxy) adv = '可以买反物质星系';
    else if (s.canBoost) adv = '可以维度提升，立刻买';
    else if (s.canSac) adv = '献祭倍率够了，可以献祭';
    else if (s.req && !s.req.ok && s.infinitied === 0) {
      const left = s.req.amount - s.req.have;
      adv = `攒第 ${s.req.tier} 维度：还差 ${left} 个`;
    } else if (s.infinitied > 0) adv = `继续攒反物质冲击下一次大坍缩（现有 ${ipTxt} IP）`;
    else adv = '继续买维度，等提升';
  }
  // 断无限的两个前置：完成普通挑战 C12 → 解锁大坍缩自动购买器 → 间隔压到 100ms
  if (!broken && s.c12 === false) adv += ' · 断无限需先做 C12';
  else if (!broken && s.bc && !s.bc.maxed && s.bc.unlocked) adv += ` · 购买器间隔 ${Math.round(s.bc.interval / 100) / 10}s`;
  return adv;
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
        // 大坍缩由守护进程按策略执行；策略关闭时才交给游戏自带的自动购买器
        try {
          A.bigCrunch.isActive = ${ctl.crunchMode === 'off' ? 'true' : 'false'};
          if (player.break) { A.bigCrunch.mode = AUTO_CRUNCH_MODE.X_HIGHEST; A.bigCrunch.xHighest = 5; }
        } catch (e) {}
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
    if (ctl.chAction === 'exit') {
      const expr = `(() => {
        const cur = player.challenge.normal.current || player.challenge.infinity.current || 0;
        const C = player.challenge.normal.current ? NormalChallenge : InfinityChallenge;
        if (!cur) return 'none';
        const x = C(cur);
        if (!x || !x.isRunning) return 'none';
        x.exit();
        const left = player.challenge.normal.current || player.challenge.infinity.current || 0;
        return left ? 'exit-failed' : 'exited:' + cur;
      })()`;
      const r = await conn.evaluate(expr);
      log('退出挑战 -> ' + r);
      if (r === 'none') return { ok: false, msg: '当前没有在挑战里' };
      if (r === 'exit-failed') return { ok: false, msg: '退出没生效，游戏拒绝了这次退出' };
      return { ok: true, msg: '已退出挑战 ' + r.split(':')[1] };
    }
    // 挑战 1（C1"第 1 维度自动购买器"）在游戏源码里 start() 直接 return，是首次无限自动完成的条目，进不去
    const expr = `(() => {
      const id = ${id};
      const kind = ${JSON.stringify(kind)};
      const C = kind === 'infinity' ? InfinityChallenge : NormalChallenge;
      const x = C(id);
      if (!x) return 'missing';
      if (kind === 'normal' && id === 1) return 'c1-auto';
      if (!x.isUnlocked) return 'locked';
      if (x.isRunning) return 'running';
      x.start();
      const cur = kind === 'infinity' ? player.challenge.infinity.current : player.challenge.normal.current;
      return cur === id ? 'started' : 'blocked';
    })()`;
    const r = await conn.evaluate(expr);
    log('进入挑战 ' + kind + ' ' + id + ' -> ' + r);
    const label = (kind === 'infinity' ? 'IC' : 'C') + id;
    if (r === 'started') return { ok: true, msg: '已进入 ' + label };
    if (r === 'running') return { ok: true, msg: label + ' 已经在运行中' };
    if (r === 'c1-auto') return { ok: false, msg: 'C1 是"第 1 维度自动购买器"，首次无限自动完成，游戏不允许进入（不用管它）' };
    if (r === 'locked') return { ok: false, msg: label + ' 还没解锁' };
    if (r === 'missing') return { ok: false, msg: label + ' 不存在' };
    return { ok: false, msg: label + ' 进入失败：游戏拒绝了（可能要求先大坍缩或当前状态不允许）' };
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
      canBoost: s.canBoost, canGalaxy: s.canGalaxy, canSac: s.canSac, canCrunch: s.canCrunch, dims: s.dims,
      ip: s.ip, ipGain: s.ipGain, infinitied: s.infinities, broken: s.broken, canBreak: s.canBreak, ids: s.ids });
    st.challenge = s.challenge; st.chN = s.chN; st.chI = s.chI; st.ach = s.ach;
    // 记录本轮从什么时候开始：游戏自己（或手动）坍缩时也要重置计时
    const infCount = Number(String(s.infinities == null ? 0 : s.infinities));
    if (lastInfCount !== null && infCount > lastInfCount) lastCrunchTs = Date.now();
    lastInfCount = infCount;
    st.ups = s.ups || [];
    st.nextUp = nextUpgrade(s.ups, !!(c.autoBreak !== false && !s.broken));
    st.bups = s.bups || [];
    st.nextBup = nextBreakUp(s.bups);
    st.bc = s.bc; st.c12 = s.c12;
    st.abs = s.abs || [];
    st.run = s.run || null;
    if (s.run && s.run.n > 0 && s.run.ms > 0) {
      st.runSec = Math.round(s.run.ms / s.run.n / 1000);
      st.ipPerHour = Math.round(s.run.ip / s.run.ms * 3600000);
    }
    st.crunchMode = c.crunchMode;
    // 深推里程碑：优先下一个无限挑战的解锁（看本轮最高反物质），其次无限维度 1（1e8 IP）
    let ms = null;
    // 支持 "1e2000" 这种超出 double 范围的指数串
    const lg = (v) => {
      const s = String(v == null ? 0 : v).replace('e+', 'e');
      const m = s.match(/^([\d.]+)e(\d+)$/i);
      if (m) return Math.log10(Number(m[1])) + Number(m[2]);
      const n = Number(s);
      return isFinite(n) && n > 0 ? Math.log10(n) : 0;
    };
    const sci = (v) => {
      const s = String(v == null ? 0 : v).replace('e+', 'e');
      const m = s.match(/^([\d.]+)e(\d+)$/i);
      if (m) return (Math.round(Number(m[1]) * 100) / 100) + 'e' + m[2];
      return s;
    };
    if (s.icNext && !s.icNext.un) ms = { kind: 'ic', label: `IC${s.icNext.i} 解锁`, have: sci(s.etMaxAM), need: sci(s.icNext.need) };
    else if (!s.idUn) ms = { kind: 'id', label: '无限维度 1', have: sci(s.ip), need: '1e8' };
    if (ms) ms.pct = Math.min(1, Math.max(0, lg(ms.have) / Math.max(1, lg(ms.need))));
    st.milestone = ms;
    st.maxAM = s.maxAM;
    // 深推兜底：本轮太久没坍缩就强制坍一次
    const maxMin = Number(c.crunchMaxMin);
    const forceCrunch = maxMin > 0 && (Date.now() - lastCrunchTs) > maxMin * 60000;
    st.advice = buildAdvice(st, c);
    failCount = 0;

    if (s.req && !s.req.ok && !(s.infinities > 0)) {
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
      const r = JSON.parse(await cc.evaluate(stepExpr(Object.assign({}, c, { __forceCrunch: forceCrunch }))));
      st.action = Object.keys(r).join(',');
      if (r.crunch) { lastCrunchTs = Date.now(); }
      const now = Date.now();
      if ((st.action && st.action !== 'buy') || now - lastLog > 30000) {
        lastLog = now;
        const ds = (s.dims || []).filter(x => Number(x.a) >= 1).slice(0, 6).map(x => `D${x.t}:${fmt(x.a)}`).join(' ');
        const ipPart = (s.infinities > 0 || s.broken) ? ` IP:${fmt(s.ip)} (+${fmt(s.ipGain)})` : '';
        const ratePart = st.ipPerHour ? ` ≈${st.ipPerHour} IP/时` : '';
        log(`AM ${fmt(s.am)} (+${fmt(s.rate)}/s) 提升:${s.boosts} 星系:${s.galaxies}${ipPart}${ratePart} ${ds} -> ${st.action}`);
      }
    }
  } catch (e) {
    connected = false;
    try { if (conn) conn.close(); } catch (_) {}
    conn = null;
    failCount++;
    st.error = e.message;
    if (Date.now() - lastErrLog > 30000) { lastErrLog = Date.now(); log('执行失败: ' + e.message); }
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

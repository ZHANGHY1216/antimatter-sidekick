const { connect } = require('./cdp');

(async () => {
  const c = await connect();
  const q = async (expr) => {
    try { return await c.evaluate(expr); } catch (e) { return 'ERR ' + e.message; }
  };
  console.log('Autobuyers keys:', await q('JSON.stringify(Object.keys(Autobuyers))'));
  console.log('crunchValues keys:', await q('JSON.stringify(Object.keys(bigCrunchResetValues))'));
  console.log('canCrunch:', await q('String(Player.canCrunch)'));
  console.log('IP gain:', await q('(() => { try { return bigCrunchResetValues.ipGain.toString(); } catch(e) { return "n/a"; } })()'));
  console.log('sacrifice nextBoost:', await q('Sacrifice.nextBoost.toString()'));
  console.log('player.auto keys:', await q('JSON.stringify(Object.keys(player.auto || {}))'));
  c.close();
})().catch(e => { console.error('ERR', e.message); process.exit(1); });


const $ = id => document.getElementById(id);
const RING_C = 2 * Math.PI * 84;
$('ring').style.strokeDasharray = RING_C;
let speedHistory = [];
let lastFile = '';
function fmtBytes(n) {
  if (!n || n < 0) return '—';
  const units = ['B','KiB','MiB','GiB','TiB'];
  let i = 0, v = n;
  while (v >= 1024 && i < units.length - 1) { v /= 1024; i++; }
  return v.toFixed(v >= 100 ? 0 : v >= 10 ? 1 : 2) + ' ' + units[i];
}
function fmtSpeed(n) { return n > 0 ? fmtBytes(n) + '/s' : '—'; }
function fmtEta(sec) {
  if (sec == null || !isFinite(sec) || sec <= 0) return '—';
  sec = Math.round(sec);
  const h = Math.floor(sec / 3600), m = Math.floor(sec % 3600 / 60), s = sec % 60;
  if (h > 0) return h + 'h ' + m + 'm';
  if (m > 0) return m + 'm ' + s + 's';
  return s + 's';
}
function escapeHtml(s) {
  return String(s).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
}
function renderList(el, items, emptyText) {
  if (!items || !items.length) { el.innerHTML = '<div class="empty">' + emptyText + '</div>'; return; }
  el.innerHTML = items.map(x => {
    const name = x.filename || '未知文件';
    const bvid = x.bvid || '';
    return '<div class="queue-item"><div class="name mono">' + escapeHtml(name) + '</div><div class="bvid mono">' + escapeHtml(bvid) + '</div></div>';
  }).join('');
}
function drawSpark() {
  const c = $('spark'), ctx = c.getContext('2d');
  const w = c.width, h = c.height;
  ctx.clearRect(0, 0, w, h);
  const data = speedHistory.slice(-60);
  if (!data.length) return;
  const max = Math.max.apply(null, data.concat([1]));
  const step = data.length > 1 ? w / (data.length - 1) : w;
  ctx.beginPath();
  data.forEach((v, i) => {
    const x = i * step;
    const y = h - (v / max) * (h - 6) - 3;
    if (i === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y);
  });
  const stroke = ctx.createLinearGradient(0, 0, 0, h);
  stroke.addColorStop(0, '#56d364');
  stroke.addColorStop(1, '#2f81f7');
  ctx.strokeStyle = stroke;
  ctx.lineWidth = 2;
  ctx.lineJoin = 'round';
  ctx.stroke();
  ctx.lineTo(w, h);
  ctx.lineTo(0, h);
  ctx.closePath();
  const fill = ctx.createLinearGradient(0, 0, 0, h);
  fill.addColorStop(0, '#56d36433');
  fill.addColorStop(1, '#2f81f700');
  ctx.fillStyle = fill;
  ctx.fill();
}
async function tick() {
  try {
    const r = await fetch('/biliup-progress', { cache: 'no-store' });
    if (!r.ok) throw new Error('HTTP ' + r.status);
    const d = await r.json();
    const active = !!d.active;
    $('status').textContent = active ? '上传中' : '空闲';
    $('status').className = 'badge ' + (active ? 'on' : 'off');
    if (d.filename && d.filename !== lastFile) { lastFile = d.filename; speedHistory = []; }
    $('filename').textContent = d.filename || '等待任务';
    $('bvid').textContent = d.bvid || '—';
    const pct = Math.max(0, Math.min(100, Number(d.percent) || 0));
    $('ring').style.strokeDashoffset = RING_C * (1 - pct / 100);
    $('bar').style.width = pct + '%';
    $('percent').textContent = pct.toFixed(1) + '%';
    $('bytes').textContent = d.size ? fmtBytes(d.bytes) + ' / ' + fmtBytes(d.size) : '—';
    const speed = Number(d.speed) || 0;
    $('speed').textContent = fmtSpeed(speed);
    $('eta').textContent = fmtEta(Number(d.eta));
    $('queue').textContent = d.queue == null ? '—' : d.queue;
    $('failed').textContent = d.failed == null ? '—' : d.failed;
    if (active && speed > 0) {
      speedHistory.push(speed);
      if (speedHistory.length > 120) speedHistory.shift();
    }
    drawSpark();
    $('queueCount').textContent = d.queue == null ? 0 : d.queue;
    $('failedCount').textContent = d.failed == null ? 0 : d.failed;
    renderList($('queueList'), d.queueItems, '队列为空');
    renderList($('failedList'), d.failedItems, '没有失败任务');
    $('updated').textContent = '最后更新：' + new Date().toLocaleTimeString();
  } catch (e) {
    $('status').textContent = '连接失败';
    $('status').className = 'badge err';
    $('updated').textContent = e.message;
  } finally {
    setTimeout(tick, 1000);
  }
}
tick();

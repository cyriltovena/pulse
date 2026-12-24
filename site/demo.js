const el = id => document.getElementById(id)
const time = el('time')
// Match the one-minute sample in Tests.m (captureDemo and PUDemoFrame).
const cpu = [
  13,16,11,12,14,21,17,26,19,14,11,18,15,17,28,41,52,33,38,22,
  17,13,16,14,11,21,16,23,18,22,38,62,49,56,70,65,88,74,81,65,
  48,37,45,28,19,15,24,18,15,19,14,12,31,39,23,16,19,15,12,16,14
]
const memory = cpu.map((v,t) => 12.2 + t * .018 + .035 * v + .10 * Math.sin(t))
const gpu = cpu.map((_,t) => 7 + 2 * Math.cos(t * .6) + .42 * cpu[(t + 2) % cpu.length])
const down = cpu.map((_,t) => 120 + 4400 * Math.exp(-(((t-13)/2)**2)) + 2300 * Math.exp(-(((t-36)/5)**2)))
const up = cpu.map(v => 4.7 * v)
const network = down.map((v,t) => (v + up[t]) / 1000)
const metrics = [
  {label:'CPU', unit:'%', color:'#ff5667', values:cpu,
    rows: t => [['swift-frontend',38.2], ['Xcode',14.6], ['Safari',8.3]].map(([name,v]) => [name, v * cpu[t] / 88])},
  {label:'Memory', unit:'GiB', color:'#b69afe', values:memory,
    rows: () => [['Xcode',2690/1024], ['swift-frontend',1820/1024], ['Safari',1350/1024]]},
  // The native sample has no GPU process counters. Illustrate GPU time
  // separately from the whole-device utilization shown on the chart.
  {label:'GPU', unit:'%', rowUnit:'ms/s', color:'#54e2c6', values:gpu,
    rows: t => [['Simulator',gpu[t]*5.4], ['Safari',gpu[t]*2.1], ['Xcode',gpu[t]*1.3]]},
  {label:'Network', unit:'MB/s', rowUnit:'KB/s', color:'#61bfff', values:network,
    rows: t => [['Safari',down[t]*.72,up[t]*.1], ['Xcode',down[t]*.12,up[t]*.6], ['Mail',down[t]*.08,up[t]*.2]]}
]
for (const metric of metrics) {
  metric.max = Math.max(...metric.values)
  metric.peak = metric.values.indexOf(metric.max)
}

const buttons = []
let active = 0
const y = (metric, value) => 170 - 160 * value / metric.max
const path = metric => 'M' + metric.values.map((v, i) => i * 10 + ',' + y(metric, v).toFixed(2)).join(' L')
const stamp = t => t === 60 ? '10:42:00' : '10:41:' + String(t).padStart(2, '0')
const format = (metric, t) => metric.values[t].toFixed(metric.unit === '%' ? 0 : 1)

function showTime(t) {
  time.value = t
  const metric = metrics[active]
  metrics.forEach((m, i) => buttons[i].querySelector('b').firstChild.data = format(m, t))
  const reading = stamp(t) + ' · ' + format(metric,t) + metric.unit
  el('reading').textContent = reading
  time.setAttribute('aria-valuetext', metric.label + ' ' + reading)
  el('point').style.left = t / 60 * 100 + '%'
  el('point').style.top = y(metric, metric.values[t]) / 180 * 100 + '%'
  el('cursor').setAttribute('d', 'M' + t * 10 + ' 10v160')

  const rows = metric.rows(t)
  rows.forEach(([name, value, upload], rank) => {
    const row = el('rows').children[rank]
    row.querySelector('i').textContent = name === 'swift-frontend' ? '<>' : name[0]
    row.querySelector('div').textContent = name
    row.querySelector('b').textContent = value.toFixed(1) + ' ' + (metric.rowUnit || metric.unit)
    row.querySelector('strong').textContent = upload == null ? '' : upload.toFixed(1) + ' KB/s'
    row.style.setProperty('--value', 100 * value / rows[0][1] + '%')
  })
}

function select(index) {
  active = index
  const metric = metrics[index]
  buttons.forEach((button, i) => button.setAttribute('aria-pressed', i === index))
  el('demo').style.setProperty('--accent', metric.color)
  el('trace').setAttribute('d', path(metric))
  el('area').setAttribute('d', path(metric) + ' V170 H0 Z')
  el('demo').classList.toggle('traffic', metric.values === network)
  el('unit').textContent = metric.values === network ? 'Down' : metric.label
  showTime(time.valueAsNumber)
}

metrics.forEach((metric, i) => {
  const button = document.createElement('button')
  button.style.setProperty('--color', metric.color)
  button.innerHTML = metric.label + '<b>0<small>' + metric.unit + '</small></b>' +
    '<svg viewBox="0 0 600 180" preserveAspectRatio="none" aria-hidden="true"><path vector-effect="non-scaling-stroke" d="' + path(metric) + '"/></svg>'
  button.onclick = () => select(i)
  buttons.push(button)
  el('metrics').append(button)
})
el('rows').innerHTML = '<li><i aria-hidden="true"></i><div></div><span></span><b></b><strong></strong></li>'.repeat(3)
select(0)
function hold() {
  el('release').hidden = false
  time.focus({preventScroll:true})
}
el('peak').onclick = () => {
  showTime(metrics[active].peak)
  hold()
}
el('release').onclick = () => {
  el('release').hidden = true
  time.focus({preventScroll:true})
}
time.onpointerdown = hold
time.oninput = () => {
  hold()
  showTime(time.valueAsNumber)
}
time.onpointermove = event => {
  if (event.pointerType === 'mouse' && el('release').hidden && !event.buttons) {
    const rect = time.getBoundingClientRect()
    showTime(Math.round(60 * (event.clientX - rect.left) / rect.width))
  }
}

el('copy').onclick = async () => {
  try {
    await navigator.clipboard.writeText(el('brew').textContent)
    el('feedback').textContent = 'Copied. Run pulse after installation.'
  } catch {
    window.getSelection().selectAllChildren(el('brew'))
    el('feedback').textContent = 'Press ⌘C to copy.'
  }
}

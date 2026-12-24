const el = id => document.getElementById(id)
const time = el('time')
const names = ['swift-frontend', 'Xcode', 'Safari', 'Simulator']
const icons = ['<>', 'X', 'S', '◫']

// One minute of fictional activity. Build each total from the same processes
// shown below the chart, plus a small background load.
function sample(t) {
  const pulse = (center, width) => Math.exp(-(((t - center) / width) ** 2))
  const build = pulse(36, 4.7) + .36 * pulse(16, 1.8)
  const browse = pulse(9, 2.4) + .65 * pulse(53, 1.2)
  const render = pulse(43, 3) + .4 * pulse(19, 1.6)
  const noise = Math.abs(Math.sin(t * 1.57) * Math.cos(t * .75))
  return [
    [48 * build, 3 + 17 * build + 4 * noise, 2 + 17 * browse, 2 + 22 * render + 5 * build],
    [1.8 * build, 2.2 + 1.5 * build, 1.4 + 1.1 * browse, .8 + 1.3 * render + t / 60],
    [1 * build, 4 + 20 * build, 3 + 28 * browse + 7 * noise, 2 + 64 * render],
    [.1 * build, .2 + 2.3 * build, .2 + 8.5 * browse, .1 + 1.3 * render]
  ]
}
const minute = Array.from({length: 61}, (_, t) => sample(t))
const metrics = [
  ['CPU', '%', '#ff5667', 11],
  ['Memory', 'GiB', '#b69afe', 5.7],
  ['GPU', '%', '#54e2c6', 3],
  ['Network', 'MB/s', '#61bfff', .5]
].map(([label, unit, color, background], index) => {
  const values = minute.map(row => row[index].reduce((a,b) => a+b, background))
  const max = Math.max(...values)
  return {label, unit, color, values, peak: values.indexOf(max), max}
})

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

  const values = minute[t][active]
  const order = names.map((_, i) => i).sort((a,b) => values[b] - values[a])
  order.slice(0,3).forEach((i, rank) => {
    const row = el('rows').children[rank]
    row.querySelector('i').textContent = icons[i]
    row.querySelector('div').textContent = names[i]
    row.querySelector('b').textContent = values[i].toFixed(1) + ' ' + metric.unit
    row.style.setProperty('--value', 100 * values[i] / values[order[0]] + '%')
  })
}

function select(index) {
  active = index
  const metric = metrics[index]
  buttons.forEach((button, i) => button.setAttribute('aria-pressed', i === index))
  el('demo').style.setProperty('--accent', metric.color)
  el('trace').setAttribute('d', path(metric))
  el('area').setAttribute('d', path(metric) + ' V170 H0 Z')
  el('unit').textContent = metric.label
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
el('rows').innerHTML = '<li><i aria-hidden="true"></i><div></div><span></span><b></b></li>'.repeat(3)
select(0)
el('peak').onclick = () => showTime(metrics[active].peak)
time.oninput = () => showTime(time.valueAsNumber)
time.onpointermove = event => {
  if (event.pointerType === 'mouse' && !event.buttons) {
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

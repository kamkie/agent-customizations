'use strict'
const $ = id => document.getElementById(id)
const {title,head,base,files,stories,hunks,notes,mapping} = JSON.parse($('data').textContent)
const esc = s => String(s).replace(/[&<>"']/g, c =>
  ({'&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;'}[c]))
const seq = (start, count) => Array.from({length:count}, (_,i) => start+i)
const ids = (f,side,nums) => nums.map(n => f+'/'+side+'/'+n)
const storyRows = stories.map(s => s.parts.flatMap(([id,a,b]) =>
  [...ids(hunks[id].f,'a',a), ...ids(hunks[id].f,'b',b)]))
const fileRows = files.map((f,i) => ['a','b'].flatMap(s => ids(i,s,Object.keys(f.changes[s]))))
const fileParts = files.map(() => [])
for (const h of hunks) fileParts[h.f].push([h.i,seq(h.a,h.d),seq(h.b,h.n)])
const all = new Set(fileRows.flat())
const decision = new Map(stories.map((story,i)=>[story.key,i]))
const text = id => {
  const [f,s,n] = id.split('/')
  return files[f][s][n]
}
const search = (label,rows) => [label,...rows.map(text)].join('\n').toLowerCase()
const byFile = files.map((f,i) => search(f.p,fileRows[i]))
const byStory = stories.map((s,i) => search([s.title,s.before,s.after,s.ask,
  ...s.files.map(f=>files[f].p), ...s.focus.map(d=>d[0])].join('\n'),storyRows[i]))

const key = 'review-by-change:v1:'+base+':'+head+':'+mapping
let reviewed = new Set(), partial = new Map(), persistent = true
let view, index, listing, fragments, stacked = matchMedia('(max-width:760px)').matches
const count = rows => rows.reduce((n,id) => n+Number(reviewed.has(id)),0)
function restore() {
  try {
    const saved = JSON.parse(localStorage.getItem(key) || '{}')
    reviewed = new Set((saved.lines || []).filter(id => all.has(id)))
    partial = new Map(saved.partial || [])
  } catch { persistent = false }
}
function toggle(rows) {
  // Undoing a bulk review preserves previously checked subranges.
  const signature = [...rows].sort().join(',')
  const missing = rows.filter(id => !reviewed.has(id))
  if (missing.length) {
    if (missing.length < rows.length) partial.set(signature,missing)
    for (const id of missing) reviewed.add(id)
  } else {
    for (const id of partial.get(signature) || rows) reviewed.delete(id)
    for (const span of partial.keys()) {
      if (span.split(',').some(id => !reviewed.has(id))) partial.delete(span)
    }
  }
  try {
    localStorage.setItem(key,JSON.stringify({lines:[...reviewed],partial:[...partial]}))
    persistent = true
  } catch { persistent = false }
  progress()
}
const number = n => String(n+1).padStart(2,'0')
const link = (to,label) => `<a href="#${to}">${esc(label)}</a>`
const changes = (minus,plus) => `<span class="plus">+${plus}</span> <span class="minus">−${minus}</span>`
function rail() {
  const q = $('query').value.trim().toLowerCase()
  const file = listing === 'file'
  $('stories').classList.toggle('selected',!file)
  $('files').classList.toggle('selected',file)
  $('rail').innerHTML = (file ? files : stories).map((item,i) => {
    if (!(file ? byFile : byStory)[i].includes(q)) return ''
    const rows = (file ? fileRows : storyRows)[i], read = count(rows)
    const active = (view === 'file') === file && i === index
    return `<a class="entry ${active?'selected':''}" href="#${listing}/${i}">
      <span>${read===rows.length?'✓':number(i)}</span>${esc(file?item.p:item.title)}
      <small>${read&&read<rows.length?read+'/'+rows.length:''}</small></a>`
  }).join('') || '<p>No matches</p>'
}
function intro() {
  if (view === 'file') {
    const f = files[index]
    const owners = new Set([...Object.values(f.changes.a),...Object.values(f.changes.b)])
    $('intro').innerHTML = `<small>FILE ${number(index)} &nbsp; ${changes(f.minus,f.plus)}</small>
      <h1>${esc(f.p)}</h1><div class="links">${[...owners].map(k=>{
        const i = stories.findIndex(s=>s.key===k)
        return link('story/'+i,stories[i].title)
      }).join('')}</div>`
    $('tabs').textContent = 'File diff · '+fileParts[index].length+' hunks'
    return
  }
  const s = stories[index]
  $('intro').innerHTML = `<div class="tools"><small>CHANGE ${number(index)} / ${stories.length}</small>
    ${index?link('story/'+(index-1),'← Previous'):''}
    ${index+1<stories.length?link('story/'+(index+1),'Next →'):''}
    <button id="whole"></button></div>
    <h1>${esc(s.title)}</h1>
    <div class="compare"><div><small class="minus">BEFORE</small><p>${esc(s.before)}</p></div>
    <div><small class="plus">AFTER</small><p>${esc(s.after)}</p></div></div>
    <p class="question"><b>Check</b> ${esc(s.ask)}</p>`
  $('whole').onclick = () => toggle(storyRows[index])
  $('tabs').innerHTML = `<a href="#story/${index}" class="${view==='story'?'selected':''}">Related diffs · ${s.focus.length}</a>
    <a href="#all/${index}" class="${view==='all'?'selected':''}">All changes &nbsp; ${changes(...s.counts)}</a>`
}

function pathLabel(block,side) {
  const name = side==='a'?'Before':'After'
  if (!block) return `<span>${name} · ${side==='a'?'New fragment':'Removed fragment'}</span>`
  const [f,lo,hi] = block
  const title = name+' · '+files[f].p+' · '+lo+(hi===lo?'':'–'+hi)
  if (view==='file') return `<span>${esc(title)}</span>`
  const first = Object.keys(files[f].changes[side]).find(n=>Number(n)>=lo && Number(n)<=hi)
  if (first) return link('file/'+f+'/'+f+'/'+side+'/'+first,title+' ↗')
  const nearest = fileParts[f].reduce((a,b)=>
    Math.abs(hunks[a[0]][side]-lo)<Math.abs(hunks[b[0]][side]-lo)?a:b)
  return link('file/'+f+'/'+nearest[0],title+' ↗')
}
function highlight(a,b) {
  let left=0, right=0
  while (left<a.length && a[left]===b[left]) left++
  while (right<Math.min(a.length,b.length)-left && a.at(-1-right)===b.at(-1-right)) right++
  if (left+right<Math.max(a.length,b.length)*0.45 || left+right===a.length) return esc(a)
  return esc(a.slice(0,left))+'<mark>'+esc(a.slice(left,a.length-right))+'</mark>'+esc(a.slice(a.length-right))
}
function fragment(label,left,right,pairs,hunk) {
  const rows = []
  const related = new Set()
  function cell(block,side,n,peer,other) {
    if (!n) return '<div class="gap"></div>'
    const f = files[block[0]], id = block[0]+'/'+side+'/'+n, owner = f.changes[side][n]
    const opposite = side==='a'?'b':'a'
    let content = esc(f[side][n])
    if (owner) {
      rows.push(id)
      if (view==='story' && decision.get(owner)!==index) related.add(decision.get(owner))
      if (other && files[peer[0]].changes[opposite][other]) {
        content = highlight(f[side][n],files[peer[0]][opposite][other])
      }
    }
    const sign = owner ? (side==='a'?'−':'+') : ''
    const num = owner ? link('all/'+decision.get(owner)+'/'+id,n) : n
    const eol = f.eol[side==='a'?0:1]
    return `<div class="line ${owner?side:''}" ${owner?'data-row="'+id+'"':''}>
      <span>${num} ${sign}</span><code>${content || ' '}${!eol && n===f.lengths[side]?'<em> No final newline</em>':''}</code></div>`
  }
  const before = pairs.map(([a,b])=>cell(left,'a',a,right,b))
  const after = pairs.map(([a,b])=>cell(right,'b',b,left,a))
  const a = pathLabel(left,'a'), b = pathLabel(right,'b')
  const body = stacked ? a+before.join('')+b+after.join('') :
    `<div class="pair">${a}${b}</div>`+before.map((line,i)=>`<div class="pair">${line}${after[i]}</div>`).join('')
  const i = fragments.push({rows,hunk,label})-1
  const links = [...related].map(n=>link('story/'+n,number(n)+' · '+stories[n].title)).join('')
  return `<article id="part-${i}"><div class="cap"><strong>${esc(label)}</strong>
    <label><input type="checkbox" data-part="${i}"> <span>Reviewed</span></label></div>
    <div class="code">${body}</div>
    ${links?'<div class="links">Also in '+links+'</div>':''}</article>`
}
function raw([id,a,b]) {
  const h = hunks[id], f = files[h.f]
  let pre = 0, post = 0
  if (view==='file') {
    const prev = hunks[id-1], next = hunks[id+1]
    pre = Math.min(3,h.a-(prev?.f===h.f ? prev.a+prev.d : 1))
    post = Math.min(3,(next?.f===h.f ? next.a : f.lengths.a+1)-h.a-h.d)
  }
  const context = (x,y,n) => seq(0,n).map(j=>[x+j,y+j])
  const pairs = [...context(h.a-pre,h.b-pre,pre),
    ...seq(0,Math.max(a.length,b.length)).map(j=>[a[j],b[j]]),
    ...context(h.a+h.d,h.b+h.n,post)]
  const block = ix => {
    const nums = pairs.map(p=>p[ix]).filter(Boolean)
    return nums.length ? [h.f,nums[0],nums.at(-1)] : null
  }
  const scope = a.length+b.length===h.d+h.n ? '' : ' · selected lines'
  return fragment(f.p+' · h'+(id+1)+scope,block(0),block(1),pairs,id)
}

function progress() {
  rail()
  const total = storyRows.filter(rows=>count(rows)===rows.length).length
  $('status').textContent = `${total}/${stories.length} changes · ${reviewed.size}/${all.size} lines${persistent?'':' · session only'}`
  const group = view==='file'?fileRows[index]:storyRows[index]
  if ($('whole')) $('whole').textContent = count(group)===group.length?'✓ Reviewed · undo':'Mark whole change reviewed'
  let completed = 0
  fragments.forEach(({rows},i)=>{
    const el = $('part-'+i), box = el.querySelector('input'), n = count(rows)
    box.checked = n === rows.length
    box.indeterminate = n>0 && !box.checked
    box.nextElementSibling.textContent = box.indeterminate ? `${n}/${rows.length} lines reviewed` : 'Reviewed'
    el.classList.toggle('done',box.checked)
    el.hidden = $('hide').checked && box.checked
    if (box.checked) completed++
  })
  for (const el of $('diff').querySelectorAll('[data-row]')) {
    el.classList.toggle('seen',reviewed.has(el.dataset.row))
  }
  const finished = completed===fragments.length
  $('progress').textContent = `${completed}/${fragments.length} fragments · ${count(group)}/${group.length} lines in ${view==='file'?'file':'change'}`
  $('next').disabled = finished
  $('more').innerHTML = view==='story' ? link('all/'+index,'Review all assigned lines →') : ''
  if (finished && $('hide').checked) $('more').prepend('All visible fragments reviewed. ')
}
function jump(i) {
  const el = $('part-'+i)
  if (!el) return
  if (el.hidden) { $('hide').checked=false; progress() }
  el.scrollIntoView({block:'start'})
}
function render() {
  const [kind,n,...anchor] = location.hash.slice(1).split('/')
  view = ['story','all','file'].includes(kind)?kind:'story'
  listing = view==='file'?'file':'story'
  const items = view==='file'?files:stories
  index = /^\d+$/.test(n) && Number(n)<items.length?Number(n):0
  if (!items.length) {
    $('workspace').textContent = notes.join('\n')
    return
  }
  intro()
  fragments = []
  $('layout').textContent = stacked?'Side by side':'Stack vertically'
  const body = view==='story' ?
    stories[index].focus.map(([label,left,right,pairs],i)=>fragment(number(i)+'   '+label,left,right,pairs)) :
    (view==='all'?stories[index].parts:fileParts[index]).map(raw)
  $('diff').innerHTML = `<select id="jump" aria-label="Jump to fragment"><option value="">Jump to fragment…</option>
    ${fragments.map(({label},i)=>`<option value="${i}">${esc(label)}</option>`).join('')}</select>`+body.join('')
  $('jump').onchange = e=>{if(e.target.value!=='') jump(+e.target.value);e.target.value=''}
  progress()
  document.querySelector('main').scrollTop=0
  $('rail').querySelector('.selected')?.scrollIntoView({block:'nearest'})
  if (anchor.length) {
    const id = anchor.join('/')
    const i = fragments.findIndex(f=>view==='file' && anchor.length===1 ? String(f.hunk)===id : f.rows.includes(id))
    jump(i)
    const row = [...$('diff').querySelectorAll('[data-row]')].find(el=>el.dataset.row===id)
    if (row) {row.classList.add('target');row.scrollIntoView({block:'center'})}
  }
}

document.title = $('project').textContent = title
$('range').textContent = base.slice(0,8)+' → '+head.slice(0,8)
$('stories').textContent = 'Changes · '+stories.length
$('files').textContent = 'Files · '+files.length
$('revisions').textContent = base+' → '+head
$('coverage').textContent = `${files.length} text files, ${hunks.length} hunks, ${all.size} changed lines. ${notes.length} additional records.`
$('other').textContent = notes.join('\n')
$('scope').onclick = ()=>document.querySelector('dialog').showModal()
$('stories').onclick = ()=>{listing='story';rail()}
$('files').onclick = ()=>{listing='file';rail()}
$('query').oninput = rail
$('hide').onchange = progress
$('layout').onclick = ()=>{
  const visible = [...document.querySelectorAll('article')].find(el=>!el.hidden&&el.getBoundingClientRect().bottom>$('toolbar').getBoundingClientRect().bottom)
  const moved = document.querySelector('main').scrollTop>80
  stacked=!stacked
  render()
  if (moved && visible)jump(visible.id.slice(5))
}
$('diff').onchange = e=>{
  if (e.target.hasAttribute('data-part')) toggle(fragments[Number(e.target.dataset.part)].rows)
}
$('next').onclick = ()=>{
  const pending = [...$('diff').querySelectorAll('article:not(.done)')]
  const top = $('toolbar').getBoundingClientRect().bottom
  const next = pending.find(el=>el.getBoundingClientRect().top>top+12) || pending[0]
  if (next) jump(next.id.slice(5))
}
window.addEventListener('hashchange',render)
window.addEventListener('storage',e=>{if(e.key===key){restore();progress()}})
restore()
render()

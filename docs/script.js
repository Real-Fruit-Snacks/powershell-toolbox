(() => {
'use strict';

const $ = selector => document.querySelector(selector);
const root = document.documentElement;
const themeButton = $('#theme');
const reduced = matchMedia('(prefers-reduced-motion: reduce)');

// Browsers can stop scrolling as soon as the button edge comes into view.
function revealFocus(region, target) {
  requestAnimationFrame(() => {
    if (target === region || target !== document.activeElement || !target.matches(':focus-visible')) return;
    const gap = 12;
    const field = target.closest('#name-field');
    const item = field && field.offsetHeight + 2 * gap <= region.clientHeight ? field : target;
    const box = item.getBoundingClientRect();
    const panel = region.getBoundingClientRect();
    if (box.height + 2 * gap > region.clientHeight) return;
    const above = Math.floor(box.top - panel.top - gap);
    const below = Math.ceil(box.bottom - panel.bottom + gap);
    if (above < 0 || below > 0) {
      region.scrollBy({ top: above < 0 ? above : below, behavior: 'instant' });
    }
  });
}
for (const region of [$('#page-scroll'), $('#dialog-content')]) {
  region.addEventListener('focusin', event => revealFocus(region, event.target));
}

function setTheme(name) {
  // Switch foreground and background together, including in the transition snapshot.
  root.classList.add('theme-change');
  root.dataset.theme = name;
  $('[name=color-scheme]').content = name;
  $('[name=theme-color]').content = name === 'light' ? '#F5F7F9' : '#050507';
  themeButton.ariaLabel = themeButton.title = name === 'light' ? 'Use dark theme' : 'Use light theme';
  root.getBoundingClientRect();
  root.classList.remove('theme-change');
}
// Count every click, including those made before the next snapshot is ready.
let requestedTheme = root.dataset.theme;
let switchingTheme = false;
async function switchTheme(name) {
  requestedTheme = name;
  if (switchingTheme) return;
  switchingTheme = true;
  try {
    while (root.dataset.theme !== requestedTheme) {
      const next = requestedTheme;
      if (reduced.matches || !document.startViewTransition) {
        setTheme(next);
        continue;
      }
      const rect = themeButton.getBoundingClientRect();
      const x = rect.left + rect.width / 2, y = rect.top + rect.height / 2;
      const radius = Math.ceil(Math.hypot(Math.max(x, innerWidth-x), Math.max(y, innerHeight-y)));
      try {
        const transition = document.startViewTransition(() => setTheme(next));
        await transition.ready;
        root.animate({clipPath: [0,radius].map(r => 'circle(' + r + 'px at ' + x + 'px ' + y + 'px)')},
          {duration:440, easing:'ease-out', pseudoElement:'::view-transition-new(root)'});
        await transition.finished;
      } catch { setTheme(next); }
    }
  } finally {
    switchingTheme = false;
  }
}
themeButton.addEventListener('click', () => {
  const next = requestedTheme === 'dark' ? 'light' : 'dark';
  try {
    localStorage.setItem('rfs-theme', next);
    localStorage.setItem('color-scheme', next);
  } catch {}
  switchTheme(next);
});
window.addEventListener('storage', e => {
  if (['rfs-theme','color-scheme'].includes(e.key) && ['light','dark'].includes(e.newValue)) switchTheme(e.newValue);
});

const all = selector => [...document.querySelectorAll(selector)];
function press(group, button) {
  for (const choice of all(group)) choice.setAttribute('aria-pressed', String(choice === button));
}

setTheme(root.dataset.theme);

const copyButton = $('#copy');
const copyStatus = $('#rfs-toast');
const copyLabel = RFS.reserveLabel(copyButton.querySelector('span'), 'Copied', 'Copy manually');
let copyTimer;
let copyRequest = 0;

function setCopyLabel(label, icon) {
  copyLabel.textContent = label;
  copyButton.querySelector('use').setAttribute('href', 'rfs-icons.svg#rfs-i-' + icon);
}
function resetCopy() {
  copyRequest++;
  clearTimeout(copyTimer);
  setCopyLabel('Copy command', 'copy');
  copyButton.classList.remove('is-copied','is-warn');
  copyStatus.textContent = '';
}
copyButton.addEventListener('click', async () => {
  resetCopy();
  // A permission prompt can outlive the selected example.
  const request = copyRequest;
  const source = command;
  try {
    await navigator.clipboard.writeText(source.textContent);
  } catch {
    if (request !== copyRequest) return;
    window.getSelection().selectAllChildren(source);
    setCopyLabel('Copy manually', 'alert-triangle');
    copyButton.classList.add('is-warn');
    copyStatus.textContent = '[!] Clipboard access unavailable. Copy the selected command using your browser.';
    return;
  }
  if (request !== copyRequest) return;
  setCopyLabel('Copied', 'check-circle');
  copyButton.classList.add('is-copied');
  copyStatus.textContent = '[ok] Command copied.';
  copyTimer = setTimeout(resetCopy, 3000);
});

// These examples are fictional. No GitHub request or file access is needed.
const samples = [
  {name:'alpine-map', description:'Draw hiking routes on an offline map.', language:'TypeScript', pushed:'2026-11-01', size:3400, stars:12},
  {name:'lake-notes', description:'Keep a field journal in Markdown.', language:'PowerShell', pushed:'2026-10-04', size:620, stars:0, private:true},
  {name:'sunrise', description:'Compare sunrise times across trailheads.', language:'Python', pushed:'2026-11-09', size:8270, stars:6},
  {name:'trail-index', description:'An earlier edition of the route index.', language:'Rust', pushed:'2025-03-01', size:342, stars:5, archived:true},
  {name:'weather-feed', description:'Display the forecast at base camp.', language:'Go', pushed:'2026-03-16', size:419, stars:0, fork:true}
];
const local = ['alpine-map', 'lake-notes', 'sunrise'];
const current = {view:'list', order:'pushed', decisions:[], quit:false};
const info = $('#announcer');

function el(tag, text, style) {
  const item = document.createElement(tag);
  if (text !== undefined) item.textContent = text;
  if (style) item.className = style;
  return item;
}
// Size the command and safety note from the same options used for display and copy.
function listCommand(format, exclude) {
  return {
    parts:['.\\Get-RepoList.ps1','-Format',format,...(exclude ? ['-ExcludeForks'] : [])],
    note:format==='Object' ? 'Pass the objects to another PowerShell command to filter or sort the list.' :
      'This command lists your active GitHub account. Add -OutFile to save the result.'
  };
}
function digestCommand(source, brief) {
  const parts=['.\\Get-RepoDigest.ps1'];
  if (source !== 'local') parts.push('-GitHub');
  if (source !== 'github') parts.push('-Local');
  if (brief) parts.push('-SummaryOnly');
  return {
    parts, note:'Running this command replaces repos-digest.md in your projects folder. ' +
      (brief ? 'Names and GitHub descriptions may be private.' : 'Review paths, README text and commit details before sharing.')
  };
}
function reviewCommand(order) {
  return {
    parts:['.\\Invoke-RepoReview.ps1','-SortBy', order, '-WhatIf'],
    note:'This command previews your repositories and writes a local log. Keep -WhatIf to prevent changes on GitHub.'
  };
}
const values = select => [...$(select).options].map(option => option.value);
const commands = [
  ...values('#format').flatMap(v => [listCommand(v,true), listCommand(v,false)]),
  ...values('#source').flatMap(v => [digestCommand(v,true), digestCommand(v,false)]),
  ...values('#sort').map(reviewCommand)
];
const command = RFS.reserveLabel($('#command'), ...commands.map(c=>c.parts.join(' ')));
const commandNote = RFS.reserveLabel($('#command-note'), ...commands.map(c=>c.note));
function setCommand({parts:[script,...args], note}) {
  resetCopy();
  command.replaceChildren(el('span', script, 'rfs-tok-fn'));
  for (const part of args) command.append(' ', el('span', part, part.startsWith('-') ? 'rfs-tok-kw' : 'rfs-tok-str'));
  commandNote.textContent = note;
}
function headerSlots(selector, variants) {
  const cells = all(selector);
  const labels = [...cells.map(cell=>cell.textContent), ...variants];
  return cells.map(cell=>RFS.reserveLabel(cell, ...labels));
}
const dryRunTitle = name => 'Dry run · ' + name;
const [listTitle,, reviewTitle] = headerSlots('.bar > :first-child',
  ['Object properties', ...values('#format'), ...local.map(dryRunTitle)]);
const [count, reportSize, position] = headerSlots('.bar > :last-child',
  ['5 repositories', 'Summary', 'Full report · Excerpt', 'Repo 1 of 3', '3 of 3 reviewed']);

function scrollable(output, label) {
  const scroll = output.scrollHeight > output.clientHeight + 1;
  if (scroll) {
    output.tabIndex = 0;
    output.setAttribute('role','region');
    output.setAttribute('aria-label',label);
  } else {
    for (const k of ['role','tabindex','aria-label']) output.removeAttribute(k);
  }
}
for (const output of [$('#list-out'), $('#digest-out')]) {
  new ResizeObserver(() => scrollable(output, output.id === 'list-out' ? 'List result' : 'Report preview')).observe(output);
}

function attributes(r) {
  return {
    Name:r.name, Description:r.description, Visibility:r.private ? 'private' : 'public',
    Archived:!!r.archived, Fork:!!r.fork, Template:false, Empty:false, Language:r.language,
    Pushed:r.pushed, Stars:r.stars, Url:'https://github.com/field-kit/' + r.name
  };
}
function status(row) {
  return [row.Visibility, row.Archived && 'archived', row.Fork && 'fork'].filter(Boolean).join(', ');
}
function tableFor(rows) {
  const table = el('table');
  table.setAttribute('aria-label', 'Repository summary');
  const head = table.createTHead().insertRow();
  for (const title of ['Repository','Status','Language','Last push']) {
    const cell = el('th', title);
    cell.scope = 'col';
    head.append(cell);
  }
  const body = table.createTBody();
  for (const row of rows) {
    const tr = body.insertRow(), name = el('th',row.Name);
    name.scope = 'row';
    tr.append(name, el('td',status(row)), el('td',row.Language));
    tr.insertCell().append(el('time',row.Pushed));
  }
  return table;
}
function previewCode(format, rows) {
  const block = el('pre'), code = el('code');
  block.append(code);
  const add = (text,token) => code.append(el('span', text, token && 'rfs-tok-' + token));
  if (format === 'JSON') {
    const parts = JSON.stringify(rows,null,2).split(/("(?:\\.|[^"\\])*"|\btrue\b|\bfalse\b|\b\d+\b)/g);
    parts.forEach((part,i) => add(part, i % 2 ? (part.startsWith('"') ? (parts[i+1].startsWith(':') ? 'fn' : 'str') : 'num') : ''));
  } else if (format === 'CSV') {
    const line = xs => xs.map(x => '"' + (typeof x === 'boolean' ? (x ? 'True' : 'False') : String(x).replaceAll('"','""')) + '"').join(',');
    add(line(Object.keys(rows[0])),'fn');
    for (const row of rows) add('\n'+line(Object.values(row)), 'str');
  } else if (format === 'Markdown') {
    add('# Repos: current user (' + rows.length + ')\n\n','kw');
    add('| Repo | Description | Status | Language | Pushed |\n|---|---|---|---|---|','fn');
    for (const row of rows) add(`\n| [${row.Name}](${row.Url}) | ${row.Description} | ${status(row)} | ${row.Language} | ${row.Pushed} |`);
  } else {
    for (const [i,row] of rows.entries()) {
      if (i) add('\n');
      for (const [key,val] of Object.entries(row)) {
        add(key.padEnd(12) + ' ','fn');
        add((typeof val==='boolean' ? (val ? 'True' : 'False') : val) + '\n');
      }
    }
  }
  return block;
}
function showList() {
  const format = $('#format').value;
  const exclude = $('#forks').checked;
  const rows = samples.filter(r => !exclude || !r.fork).map(attributes);
  const output = $('#list-out');
  listTitle.textContent = {Table:'Sample summary', Object:'Object properties'}[format] || format;
  count.textContent = rows.length + ' repositories';
  output.replaceChildren(format==='Table' ? tableFor(rows) : previewCode(format,rows));
  output.scrollTop = 0;
  scrollable(output, 'List result');
  setCommand(listCommand(format, exclude));
  info.textContent = `${format} preview. ${rows.length} sample repositories.`;
}
function showDigest() {
  const source = $('#source').value, brief = $('#summary').checked;
  const output = $('#digest-out');
  output.replaceChildren(el('h4','Repo digest'));
  reportSize.textContent = brief ? 'Summary' : 'Full report · Excerpt';
  if (source !== 'local') {
    const repos = samples.filter(r => !r.fork && !r.archived).sort((a,b)=>b.pushed.localeCompare(a.pushed));
    output.append(el('h5','GitHub repos ('+repos.length+')'));
    const ul = el('ul');
    for (const r of repos) {
      const item = el('li'), title=el('div',undefined,'row-title');
      title.append(el('b','field-kit/'+r.name),el('span',r.language+' · '+(r.private?'Private':'Public')));
      item.append(title,el('p',r.description));
      ul.append(item);
    }
    output.append(ul);
    if (!brief) {
      output.append(el('h5','field-kit/sunrise'),el('p','Top level · src/, README.md, pyproject.toml'),
                    el('p','README · Choose a trailhead to see the first light on the ridge.'));
    }
  }
  if (source !== 'github') {
    output.append(el('h5','Local repos ('+local.length+')'));
    const ul=el('ul');
    for (const name of local) {
      const li=el('li');
      if(brief) li.append(el('span','Project  '),el('code',name));
      else {
        const row=el('div',undefined,'row-title');
        row.append(el('b',name),el('span','Branch · main'));
        li.append(row,el('p','Path · Projects/'+name), el('p','README · '+samples.find(r=>r.name===name).description));
      }
      ul.append(li);
    }
    output.append(ul);
  }
  output.scrollTop = 0;
  scrollable(output, 'Report preview');
  setCommand(digestCommand(source, brief));
  info.textContent=$('#size').textContent+' from '+$('#source').selectedOptions[0].textContent+'.';
}

function queue() {
  return samples.filter(r=>!r.fork && !r.archived).sort((a,b) => current.order === 'size' ?
    b.size - a.size : a[current.order].localeCompare(b[current.order]));
}
// Reserve each field separately so that the next repository leaves the buttons in place.
function field(tag, values, value) {
  const node = el(tag, value);
  RFS.reserveLabel(node, ...values);
  return node;
}
function showReview() {
  const choices = current.decisions;
  const list = queue(), r = list[choices.length];
  const done = !r || current.quit;
  const output = $('#repo');
  const log = $('#review-log ol');
  const size = kb => kb < 1024 ? kb+' KB' : (kb/1024).toFixed(1)+' MB';
  reviewTitle.textContent = done ? 'Dry run · Sample data' : dryRunTitle(r.name);
  position.textContent = done ? choices.length+' of '+list.length+' reviewed' : 'Repo '+(choices.length+1)+' of '+list.length;
  $('#restart').disabled = !choices.length && !current.quit;
  $('#decisions').hidden = $('#review-keys').hidden = done;
  if (done) {
    $('#review-live').scrollTop = 0;
    output.replaceChildren(el('h4',current.quit ? 'Review stopped' : 'Review complete'),
      el('p','No repositories changed. Start over to practice again.'));
  } else {
    const meta = el('div',undefined,'repo-meta');
    meta.append(field('span',['Private','Public'],r.private?'Private':'Public'),
      field('span',list.map(item=>size(item.size)),size(r.size)),
      field('span',list.map(item=>'Last push · '+item.pushed),'Last push · '+r.pushed));
    output.replaceChildren(field('h4',list.map(item=>'field-kit/'+item.name),'field-kit/'+r.name),meta,
      field('p',list.map(item=>item.description),r.description));
  }
  $('#review-log').hidden = !choices.length && !current.quit;
  log.replaceChildren();
  const addLine=(name,action)=>{
    const row=el('li');
    row.append(el('span',name),el('strong',action));
    log.append(row);
  };
  for (const c of choices) addLine(c.name,c.label);
  if (current.quit && r) addLine(r.name,'Stopped here');
  const last=log.lastElementChild;
  info.textContent=(last ? last.lastChild.textContent+'. ' : '') + $('#position').textContent+'. '+output.firstChild.textContent;
  setCommand(reviewCommand(current.order));
}
const dialog=$('#dialog');
const dialogContent=$('#dialog-content');
new ResizeObserver(() => {
  if (dialog.open) scrollable(dialogContent, 'Practice details');
}).observe(dialogContent);
const answer=$('#confirm-name');
const mismatch = '[!] Enter the exact name.';
const matchStatus = RFS.reserveLabel($('#match'), '[ok] Exact match', mismatch);
let result;
function promptFor(kind, title, copyText, done, pendingName) {
  result={kind, done, pendingName};
  $('#dialog-title').textContent=title;
  $('#dialog-copy').textContent=copyText;
  const details=kind==='details';
  dialog.classList.toggle('is-destructive',!details);
  $('#cancel').textContent=details ? 'Close' : 'Cancel';
  $('#confirm').hidden=details;
  $('#confirm').textContent=kind==='delete' ? 'Preview deletion' : 'Start over';
  $('#confirm').disabled=!!pendingName;
  $('#name-field').hidden=!pendingName;
  answer.value='';
  matchStatus.textContent='';
  dialog.showModal();
  dialogContent.scrollTop=0;
  scrollable(dialogContent, 'Practice details');
  $('#cancel').focus({preventScroll:true});
}
$('#cancel').addEventListener('click',()=>dialog.close());
answer.addEventListener('input',()=>{
  const match=answer.value===result.pendingName;
  $('#confirm').disabled=!match;
  matchStatus.textContent=match ? '[ok] Exact match' : answer.value ? mismatch : '';
  $('#match').classList.toggle('ok',match);
});
$('#dialog form').addEventListener('submit',event=>{
  event.preventDefault();
  if (!result.done || (result.pendingName && answer.value!==result.pendingName)) return;
  dialog.close();
  result.done();
});
function reset(order) {
  current.order=order;
  $('#sort').value=order;
  current.decisions=[];
  current.quit=false;
  $('#review-live').scrollTop = 0;
  showReview();
}
$('#sort').addEventListener('change',event=>{
  const value=event.target.value;
  if (!current.decisions.length && !current.quit) return reset(value);
  $('#sort').value=current.order;
  promptFor('reset','Change review order?', 'Starting a new sample review clears the current practice log.',()=>reset(value));
});
$('#restart').addEventListener('click',()=>promptFor('reset','Start over?',
  'This clears your practice log in this tab. Your GitHub account stays unchanged.',()=>{
    reset(current.order);
    $('#review-live').focus({preventScroll:true});
  }));
function decide(key) {
  const r=queue()[current.decisions.length];
  if (!r || current.quit || dialog.open) return;
  const commit=label=>{
    if (label) current.decisions.push({name:r.name,label});
    else current.quit=true;
    showReview();
    if ($('#decisions').hidden) $('#review-live').focus({preventScroll:true});
  };
  if(key==='k') commit('Kept');
  if(key==='q') commit();
  if(key==='a') commit('Would archive');
  if(key==='d') promptFor('delete','Preview deletion?',
    'Type '+r.name+' exactly to record a simulated deletion. No repository will be changed.',()=>commit('Would delete'),r.name);
  if(key==='o') promptFor('details','field-kit/'+r.name,
    [r.description,r.language+' · '+r.stars+' stars.','In PowerShell, O opens the repository in your browser.'].join(' '));
}
for(const b of all('[data-key]')) b.addEventListener('click',()=>decide(b.dataset.key));
$('#review-live').addEventListener('keydown',event=>{
  if (event.metaKey||event.altKey||event.ctrlKey||event.repeat) return;
  const key=event.key.toLowerCase();
  if (!['k','o','q','a','d'].includes(key)) return;
  event.preventDefault();
  decide(key);
});

function view(name) {
  current.view=name;
  press('[data-view]',$('#tab-'+name));
  for (const panel of all('.demo')) {
    panel.inert = panel.hidden = panel.id!=='run-'+name;
  }
  ({list:showList,digest:showDigest,review:showReview})[name]();
}
for(const b of all('[data-view]')) b.addEventListener('click',()=>view(b.dataset.view));
for(const option of all('#format,#forks')) option.addEventListener('change',showList);
for(const option of all('#source,#summary')) option.addEventListener('change',showDigest);
function linkedView(){
  const match=location.hash.match(/^#(?:tab|run)-(list|digest|review)$/);
  if (match) {
    view(match[1]);
    $('#scripts').scrollIntoView({block:'start'});
  }
}
document.addEventListener('keydown', event => {
  if (event.repeat && ['Enter', ' '].includes(event.key) && event.target.matches('button')) event.preventDefault();
});
root.classList.add('ready');
view('list');
linkedView();
window.addEventListener('hashchange',linkedView);
})();

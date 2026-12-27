'use strict';
(() => {
  const D = JSON.parse(document.getElementById('usage-data').textContent), A = CWAnalysis;
  const $ = id => document.getElementById(id);
  const fmt = n => A.valid(n) ? Math.round(n).toLocaleString('zh-CN') : '—';
  const quotaPercent = n => { const lower=Math.floor(n); return n-lower === 0.5 ? lower+lower%2 : Math.round(n); };
  const compact = n => n >= 1e8 ? (n / 1e8).toFixed(1) + '亿' : n >= 1e4 ? (n / 1e4).toFixed(1) + '万' : fmt(n);
  const time = n => A.valid(n) ? new Date(n * 1000).toLocaleString('zh-CN', {hour12:false}) : '尚未保存';
  const text = (id, value) => { $(id).textContent = value; };
  const el = (tag, content, cls) => { const node = document.createElement(tag); if (content != null) node.textContent = content; if (cls) node.className = cls; return node; };
  const state = {mode:'day', selected:null, periodPage:0, taskPage:0, samplePage:0, resetPage:0};
  const records = A.valid(D.activityHistoryStartedAt) ? D.workRecords : null;
  const growths = A.samplingGrowthByDay(D,D.days.map(row=>row.date));
  D.days = D.days.map(row => {
    const growth=growths[row.date];
    const quotaChanged=!!row.quotaChanged || growth.incompatible;
    return {...row,observedQuotaPoints:quotaChanged ? null : growth.points,quotaChanged};
  });
  const noteKey = 'CodexWeekly-notes:' + location.pathname;
  let notes = {};
  try { const saved=JSON.parse(localStorage.getItem(noteKey) || '{}'); if (saved && typeof saved === 'object' && !Array.isArray(saved)) notes=saved; } catch (_) { text('noteStatus','浏览器不允许保存备注；请在关闭页面前选择包含备注导出报告。'); }
  const taskKey = task => (task.date || task.updatedDay) + ':' + (task.id || task.title);
  let grouped = [];
  const label = r => r.rangeStart===r.rangeEnd ? r.rangeStart :
    state.mode==='month' && r.start===r.rangeStart && r.end===r.rangeEnd ? r.start.slice(0,7) :
    r.rangeStart+' 至 '+r.rangeEnd;
  // Each standalone page has a fixed snapshot. Reuse it across filters, reports and CSV.
  const readings=A.quotaReadings(D), cycles=A.quotaCycles(D,readings), resets=A.resetHistory(D,cycles);
  const dates = [D.today,...D.days.map(r=>r.date),...resets.map(e=>e.date),
    ...(records || D.activity.threads || []).map(r=>r.date || r.updatedDay)];
  if (readings.length) dates.push(A.localDateKey(readings[0].at));
  const earliest = dates.reduce((first,day)=>day>='2000-01-01' && day<first ? day : first,D.today);
  text('stamp', '额度保存：' + time(D.lastSavedAt) + '\n页面生成：' + time(D.generatedAt)); $('stamp').style.whiteSpace = 'pre-line';
  text('lifetime', '服务端累计 token ' + fmt(D.summary.lifetimeTokens));
  const quota = A.quotaStatus(D);
  const dailyQuota = A.dailyQuotaStatus(D,quota,D.today,cycles);
  text('remainingQuota',quota ? fmt(100-quotaPercent(quota.used))+'%' : '—'); text('usedQuota',quota ? fmt(quotaPercent(quota.used))+'%' : '—');
  function updateQuotaLabel(now) {
    const expired=quota && A.quotaExpired(quota,now);
    text('remainingLabel',quota?.source==='cached' ? '上次剩余（缓存）' : expired ? '上次剩余（已过期）' :
      quota?.source==='refresh' ? '当前剩余（截至读取时）' : '最近保存的剩余额度');
  }
  text('usedQuotaLabel',dailyQuota.kind === 'reset_today' ? dailyQuota.label : '重置后累计已用（长周期）');
  const dailyValue = A.valid(dailyQuota.value) ? dailyQuota.kind === 'reset_today' ? fmt(quotaPercent(dailyQuota.value))+'%' : dailyQuota.value.toFixed(2)+' 百分点' : '无法计算完整今日用量';
  text('dailyQuotaLabel',dailyQuota.label); text('dailyQuota',dailyValue);
  text('dailyQuotaNote',D.today+' · '+dailyQuota.detail);
  const windowText=minutes=>!A.valid(minutes) ? '周期未知' : minutes%1440===0 ? minutes/1440+' 天' : minutes%60===0 ? minutes/60+' 小时' : minutes+' 分钟';
  text('quotaMeaning',quota ? `${windowText(quota.duration)} · ${quota.source === 'saved' ? '保存' : '读取'}于 ${time(quota.at)}${quota.source === 'cached' ? ' · 刷新失败，保留上次数据' : ''}。累计已用包含本周期首次采样前的消耗。此页不会自动刷新。` : '尚无可用额度，缺失数据保留为空。');
  const game=A.quotaGameStatus(D,quota,Date.now()/1000,cycles);
  const durationText=days=>{
    const total=Math.floor(days*1440+1e-9), wholeDays=Math.floor(total/1440), hours=Math.floor(total%1440/60), minutes=total%60;
    if (!total) return days>0 ? '不足 1 分钟' : '0 分钟';
    return [wholeDays && wholeDays+' 天',hours && hours+' 小时',minutes && minutes+' 分钟'].filter(Boolean).join(' ');
  };
  const cumulativeText=r=>r.incompatible ? '口径有变，暂不合计' : A.valid(r.points) ? '至少 '+r.points.toFixed(2)+'%' : '记录不足';
  const excessText=r=>r.incompatible ? '口径有变，暂不比较' : !A.valid(r.netPoints) ? '记录不足' : r.netPoints>=0.005 ? '至少多用 '+r.netPoints.toFixed(2)+'%' : '差额下限 '+(r.netPoints<=-.005 ? '−' : '')+(Math.abs(r.netPoints)<.005 ? '0.00' : Math.abs(r.netPoints).toFixed(2))+'%';
  const excessNote=r=>`${r.referenceDays} 天 × (100÷7)% = ${r.referencePoints.toFixed(2)}%`+
    (r.incompatible ? '。期间有多种额度，无法合计。' : !A.valid(r.netPoints) ? '。记录不足，无法比较。' :
      r.netPoints<0 ? '。记录不全，是否实际少用未知。' : '');
  for (const mode of ['week','month']) {
    const start=A.period(D.today,mode),r=A.cumulativeExcess(D,start,D.today,cycles);
    const from=new Date(start+'T00:00:00').getTime()/1000,to=new Date(A.addDays(D.today,1)+'T00:00:00').getTime()/1000;
    const first=readings.find(q=>q.at>=from && q.at<to);
    text(mode+'Quota',cumulativeText(r)); text(mode+'QuotaNote',start+' 至 '+D.today+' · 部分记录'+(A.valid(r.points) ? '\n约合 '+(r.points/100).toFixed(2)+' 份周额度' : '')+(first ? '\n首条有效读数 '+time(first.at) : ''));
    text(mode+'Excess',excessText(r)); text(mode+'ExcessNote',excessNote(r));
    if (A.valid(r.netPoints) && r.netPoints>=0.005) $(mode+'Excess').className='ledger-gain';
  }
  const gameColor=game.modelLevel==='gain' ? '#e7ddbd' : game.modelLevel==='loss' ? '#e6b184' : '#aeb9a7';
  const gameTitle=game.modelLevel==='gain' ? '相当于多用' : game.modelLevel==='loss' ? '相当于少用' : game.modelLevel==='even' ? '基本持平' : '等记录，再比较';
  const svg=document.createElementNS('http://www.w3.org/2000/svg','svg'); svg.setAttribute('viewBox','0 0 760 300'); svg.setAttribute('role','img'); svg.setAttribute('aria-labelledby','gameSvgTitle gameSvgDesc');
  svg.innerHTML=`<title id="gameSvgTitle">以太灵摆</title><desc id="gameSvgDesc"></desc>
<defs>
  <linearGradient id="pendulumBrass" x1="0" y1="0" x2="1" y2=".4"><stop stop-color="#766d48"/><stop offset=".28" stop-color="#d9c497"/><stop offset=".55" stop-color="#a28d60"/><stop offset=".78" stop-color="#eee0b3"/><stop offset="1" stop-color="#8b7950"/></linearGradient>
  <linearGradient id="smokyQuartz" x1="0" y1="0" x2="1" y2="1"><stop stop-color="#b6bba5"/><stop offset=".38" stop-color="#697c6d"/><stop offset=".7" stop-color="#314c43"/><stop offset="1" stop-color="#c8b98f"/></linearGradient>
  <radialGradient id="pendulumAura"><stop stop-color="#bdc6a2" stop-opacity=".12"/><stop offset="1" stop-color="#bdc6a2" stop-opacity="0"/></radialGradient>
</defs>
<style>text{font-family:'Songti SC',SimSun,serif}.readout{font-family:'Bodoni 72',Didot,'Times New Roman','Songti SC',serif}.fine{font-family:-apple-system,BlinkMacSystemFont,'PingFang SC','Microsoft YaHei',sans-serif}</style>
<rect id="gameBackdrop" width="760" height="300" rx="16" fill="#10251f"/>
<rect id="gameFrame" x="12" y="12" width="736" height="276" rx="5" fill="none" stroke="#acae8a" stroke-opacity=".55" stroke-width=".7"/>
<path id="gameRule" d="M258 32V268" stroke="#aaa98a" stroke-opacity=".5" stroke-width=".7"/>
<g id="gameSprite" transform="translate(5 3)">
  <circle cx="132" cy="139" r="103" fill="url(#pendulumAura)"/>
  <g fill="none" stroke="#a9b196" stroke-width=".6">
    <circle cx="132" cy="139" r="105" stroke-opacity=".38"/>
    <circle cx="132" cy="139" r="96" stroke-dasharray=".7 5.58" stroke-opacity=".6"/>
    <path d="M132 25V38M132 240V253M18 139H31M233 139H246"/>
    <path d="M37 98Q132 44 227 98M37 180Q132 234 227 180" stroke-opacity=".38"/>
  </g>
  <g fill="#c2bd9b" font-size="8" text-anchor="middle" opacity=".8">
    <text x="132" y="20" letter-spacing="2">AETHER</text><text x="21" y="127">☾</text><text x="243" y="127">☉</text>
    <text x="46" y="71">I</text><text x="218" y="71">II</text><text x="46" y="213">IV</text><text x="218" y="213">III</text>
  </g>
  <path d="M61 225V111C61 68 87 45 132 45S203 68 203 111V225" fill="none" stroke="#554e35" stroke-width="5"/>
  <path d="M61 225V111C61 68 87 45 132 45S203 68 203 111V225" fill="none" stroke="url(#pendulumBrass)" stroke-width="2.5"/>
  <path d="M67 198V111C67 73 90 51 124 51M140 51C174 51 197 73 197 111V198" fill="none" stroke="#c3b27e" stroke-width=".5" opacity=".65"/>
  <g fill="url(#pendulumBrass)" stroke="#e0d0a0" stroke-width=".5">
    <path d="M55 223H67L71 231H51ZM197 223H209L213 231H193Z"/>
    <circle cx="132" cy="45" r="7"/><circle cx="61" cy="129" r="3"/><circle cx="203" cy="129" r="3"/>
  </g>
  <circle cx="132" cy="45" r="3" fill="#233b31" stroke="#eedfb1" stroke-width=".6"/>
  <path d="M132 53V119" stroke="#b6a171" stroke-width="1"/>
  <g fill="none" stroke="#e0cf9d" stroke-width=".8">
    <ellipse cx="132" cy="66" rx="2.4" ry="4"/><ellipse cx="132" cy="80" rx="2.4" ry="4"/><ellipse cx="132" cy="94" rx="2.4" ry="4"/><ellipse cx="132" cy="108" rx="2.4" ry="4"/>
    <circle cx="132" cy="122" r="5"/>
  </g>
  <ellipse cx="132" cy="228" rx="70" ry="19" fill="#132b23" stroke="url(#pendulumBrass)" stroke-width="1"/>
  <ellipse cx="132" cy="228" rx="61" ry="14" fill="none" stroke="#a99e73" stroke-width=".6" stroke-dasharray="1 4"/>
  <g fill="none" stroke="#c7b889" stroke-width=".6" opacity=".7">
    <ellipse cx="132" cy="228" rx="43" ry="10"/><ellipse cx="132" cy="228" rx="21" ry="5"/>
    <path d="M62 228H202M132 209V247M82 216L182 240M82 240L182 216"/>
  </g>
  <path d="M116 137L132 128L148 137L153 162L132 212L111 162Z" fill="url(#smokyQuartz)" stroke="#d6cfac" stroke-width=".8"/>
  <path d="M132 134L121 158L132 212L142 158Z" fill="#bdc9b0" fill-opacity=".27"/>
  <path d="M116 137L121 158L111 162ZM148 137L142 158L153 162L132 212Z" fill="#122e29" fill-opacity=".48"/>
  <path d="M116 137L132 145L148 137M132 145V198M111 162L121 158L132 145L142 158L153 162M121 158L132 212L142 158" fill="none" stroke="#dfdfba" stroke-width=".55" stroke-opacity=".6"/>
  <path d="M116 137L120 128H144L148 137L132 142Z" fill="url(#pendulumBrass)" stroke="#e0d0a0" stroke-width=".6"/>
  <path d="M124 129V137M132 129V140M140 129V137" stroke="#665d3c" stroke-width=".7"/>
  <path d="M125 166Q132 159 139 166Q132 173 125 166Z" fill="none" stroke="#e2dfbd" stroke-width=".7"/>
  <circle cx="132" cy="166" r="1.8" fill="#e2dfbd"/>
  <text id="gameSpriteStamp" x="132" y="277" text-anchor="middle" fill="#c5c6ae" font-size="10" letter-spacing="2.5">ÆTHER / RESERVE</text>
</g>
<g id="gameReadout" transform="translate(284 43)">
  <text id="gameSvgCaption" x="0" y="0" fill="#c5c9b8" font-size="17">以太灵摆 · 如果现在重置</text>
  <text id="gameSvgHeadline" x="0" y="47" fill="${gameColor}" font-size="26"></text>
  <text id="gameSvgNet" class="readout" x="-2" y="125" fill="${gameColor}" font-size="68"></text>
  <text id="gameSvgDetail" x="0" y="163" fill="#c5c9b8" font-size="15"></text>
  <text id="gameSvgReference" class="fine" x="0" y="199" fill="#aeb9a7" font-size="12">每日参照 100÷7 · 100% 为一份周额度</text>
  <text id="gameSvgStamp" class="fine" x="0" y="223" fill="#aeb9a7" font-size="11"></text>
</g>
`;
  let gameNarrow;
  const layoutGame=()=>{
    const narrow=$('gameArt').clientWidth<560;
    if(narrow===gameNarrow) return; gameNarrow=narrow;
    svg.setAttribute('viewBox',narrow ? '0 0 390 490' : '0 0 760 300');
    for(const [id,width,height] of [['gameBackdrop',narrow?390:760,narrow?490:300],['gameFrame',narrow?366:736,narrow?466:276]]) { svg.querySelector('#'+id).setAttribute('width',width); svg.querySelector('#'+id).setAttribute('height',height); }
    svg.querySelector('#gameSprite').setAttribute('transform',narrow ? 'translate(76 8) scale(.9)' : 'translate(5 3)');
    svg.querySelector('#gameSpriteStamp').setAttribute('opacity',narrow ? 0 : 1);
    svg.querySelector('#gameReadout').setAttribute('transform',narrow ? 'translate(27 282)' : 'translate(284 43)');
    svg.querySelector('#gameRule').setAttribute('d',narrow ? 'M27 249H363' : 'M258 32V268');
    for(const [id,wide,small] of [['gameSvgCaption',0,0],['gameSvgHeadline',47,35],['gameSvgNet',125,101],['gameSvgDetail',163,132],['gameSvgReference',199,162],['gameSvgStamp',223,183]]) svg.querySelector('#'+id).setAttribute('y',narrow ? small : wide);
    svg.querySelector('#gameSvgNet').setAttribute('font-size',narrow ? 60 : 68);
    svg.querySelector('#gameSvgDetail').setAttribute('font-size',narrow ? 14 : 15);
  };
  svg.querySelector('#gameSvgHeadline').textContent=gameTitle;
  svg.querySelector('#gameSvgNet').textContent=A.valid(game.netPoints) ? Math.abs(game.netPoints).toFixed(2)+'%' : '未知';
  svg.querySelector('#gameSvgDetail').textContent=A.valid(game.netPoints) ? `恢复 ${game.restoredPoints.toFixed(2)}% · 下次多等 ${durationText(game.delayDays)}` : '缺少有效周额度，暂不估算';
  svg.querySelector('#gameSvgStamp').textContent='额度读取：'+(quota ? time(quota.at) : '未知');
  svg.querySelector('#gameSvgDesc').textContent='截至'+(quota ? time(quota.at) : '未知')+'。'+game.dailyText+'。'+game.modelText+'。假设现在恢复到100%，下次重置改为7天后。'; $('gameArt').append(svg); layoutGame(); new ResizeObserver(()=>setTimeout(layoutGame,0)).observe($('gameArt')); 
  text('gameDaily',game.dailyText); text('gameRestored',A.valid(game.restoredPoints) ? game.restoredPoints.toFixed(2)+'%' : '未知'); text('gameDelay',A.valid(game.delayDays) ? durationText(game.delayDays) : '未知'); text('gameCost',A.valid(game.costPoints) ? game.costPoints.toFixed(2)+'%' : '未知');
  text('gameResetDates',A.valid(game.originalResetAt) ? '原定 '+time(game.originalResetAt)+'；改为 '+time(game.hypotheticalResetAt) : '缺少有效周额度或数据已过期');
  text('gameFormula',A.valid(game.netPoints) ? `恢复 ${game.restoredPoints.toFixed(2)}%，减去多等时间折合的 ${game.costPoints.toFixed(2)}%。${game.modelText}。` : '数据不足，暂不估算。');
  $('downloadGame').onclick=()=>{
    updateExpiry(Date.now()/1000);
    const copy=svg.cloneNode(true); copy.setAttribute('xmlns','http://www.w3.org/2000/svg'); copy.setAttribute('width',svg.viewBox.baseVal.width); copy.setAttribute('height',svg.viewBox.baseVal.height);
    const payload='<?xml version="1.0" encoding="UTF-8"?>\n'+new XMLSerializer().serializeToString(copy);
    const url=URL.createObjectURL(new Blob([payload],{type:'image/svg+xml;charset=utf-8'}));
    const a=el('a'); a.href=url; a.download='CodexWeekly-以太灵摆-'+D.today+'.svg'; a.click(); setTimeout(()=>URL.revokeObjectURL(url),1000);
  };
  function updateExpiry(now) {
    updateQuotaLabel(now);
    if (!A.valid(game.netPoints) || !A.quotaExpired(quota,now)) return;
    game.netPoints=null;
    text('gameDaily','数据已过期，请在程序中重新打开分析页。');
    for (const [id,value] of [['gameSvgHeadline','等记录，再比较'],['gameSvgNet','未知'],['gameSvgDetail','额度数据已过期，暂不估算']]) {
      svg.querySelector('#'+id).textContent=value; svg.querySelector('#'+id).setAttribute('fill','#aeb9a7');
    }
    svg.querySelector('#gameSvgDesc').textContent='额度数据已过期，暂不估算。';
    for (const id of ['gameRestored','gameDelay','gameCost']) text(id,'未知');
    text('gameResetDates','额度数据已过期'); text('gameFormula','额度数据已过期，请在程序中重新打开分析。');
  }
  const balanceText=points=>!A.valid(points) ? '未知' : Math.abs(points)<0.005 ? '已记录持平' : (points>0 ? '已记录多用 ' : '已记录少用 ')+Math.abs(points).toFixed(2)+'%';
  const balanceClass=points=>A.valid(points) && points>=0.005 ? 'ledger-gain' : A.valid(points) && points<=-0.005 ? 'ledger-loss' : '';
  for (const mode of ['week','month']) {
    const start=A.period(D.today,mode),sum=A.resetTotals(D,start,D.today,resets);
    text(mode+'ResetNet',sum.incompatible ? '口径有变，不合计' : sum.count ? balanceText(sum.netPoints) : '尚无重置记录');
    $(mode+'ResetNet').className=balanceClass(sum.netPoints);
    text(mode+'ResetNote',`${start} 至 ${D.today} · 已记录 ${sum.count} 次，${sum.unknownCount} 次无法估算 · 重置前最后几分钟可能漏计`);
  }
  function renderResetLedger(start,end) {
    const list=resets.filter(e=>e.date>=start && e.date<=end).reverse(),host=$('resetRows');host.replaceChildren();
    const sum=A.resetTotals(D,start,end,resets);
    text('resetScope',`${start} 至 ${end} · ${list.length} 次重置，${sum.knownCount} 次可估算 · ${sum.incompatible ? '口径有变，不合计' : !list.length ? '暂无记录' : balanceText(sum.netPoints)}${sum.unknownCount ? ' · '+sum.unknownCount+' 次未知，未计入合计' : ''}`);
    pager('resetPager',list.length,10,'resetPage',()=>renderResetLedger(start,end));
    if (!list.length) { const row=el('tr'),cell=el('td','此范围尚无已记录的重置。');cell.colSpan=7;row.append(cell);host.append(row); }
    for (const e of list.slice(state.resetPage*10,state.resetPage*10+10)) {
      const remaining=A.valid(e.afterUsed) && e.afterUsed>=0 && e.afterUsed<=100 ? (100-e.afterUsed).toFixed(2)+'%' : '未记录';
      const row=el('tr');row.append(el('td',time(e.at)),el('td',A.valid(e.observedAt) ? time(e.observedAt) : '未记录'),el('td',remaining,'num'),el('td',e.kind==='early' ? '提前重置' : '到期重置'),el('td',A.valid(e.beforeUsed) ? e.beforeUsed.toFixed(2)+'%' : '未知','num'),el('td',A.valid(e.elapsedDays) ? durationText(e.elapsedDays) : '记录中断，未知'),el('td',balanceText(e.netPoints),balanceClass(e.netPoints)));
      ['推算重置时间','首次检测时间','首次检测时剩余','类型','重置前已记录','距上次重置','本次已记录多用 / 少用'].forEach((label,i)=>row.children[i].dataset.label=label);host.append(row);
    }
  }
  function renderCollection() {
    const now=Date.now()/1000, status = A.collection(D,now);
    updateExpiry(now);
    text('savedStatus',time(D.lastSavedAt)); text('tokenThrough',status.tokensThrough || '尚未返回');
    text('tokenChecked',A.valid(D.tokensCheckedAt) ? '上次读取：'+time(D.tokensCheckedAt)+' · 服务端日期' : '服务端日期，可能延迟');
    text('activityStatus',D.activity.updatedAt ? time(D.activity.updatedAt) : '尚未采集');
    text('activityStarted',A.valid(D.activityHistoryStartedAt) ? '按日保留始于 '+time(D.activityHistoryStartedAt) : '旧版按最近活动展示，待下次保存升级');
    text('samplingStatus',status.ageMinutes === null ? '尚无快照' : '距快照保存 '+(status.ageMinutes>=1440 ? durationText(status.ageMinutes/1440) : status.ageMinutes+' 分钟'));
    text('samplingNote',`历史中有 ${status.gaps} 段间隔超过 65 分钟。${status.overdue ? '请重新打开分析页查看最新记录。' : ''}`);
  }
  renderCollection(); setInterval(renderCollection,60000);
  function preset() {
    const value = $('range').value;
    if (value === 'custom') return;
    $('end').value = D.today;
    $('start').value = value === 'all' ? earliest : A.addDays(D.today, 1 - Number(value));
  }
  function bounds() { return state.selected ? [state.selected.rangeStart, state.selected.rangeEnd] : [grouped[0].rangeStart, grouped.at(-1).rangeEnd]; }
  function pager(id, count, size, pageKey, render) {
    const host = $(id); host.replaceChildren();
    const pages = Math.ceil(count / size); if (pages <= 1) return;
    state[pageKey] = Math.min(state[pageKey], pages - 1);
    const prev = el('button', '上一页'), next = el('button', '下一页');
    prev.disabled = state[pageKey] === 0; next.disabled = state[pageKey] >= pages - 1;
    prev.onclick = () => { state[pageKey]--; render(); }; next.onclick = () => { state[pageKey]++; render(); };
    host.append(prev, el('span', `${state[pageKey] + 1} / ${pages} · ${count} 条`), next);
  }
  function select(r) {
    state.selected=r; state.taskPage=0; state.samplePage=0;
    $('tooltip').hidden=true;
    // Keep the focused SVG element alive when drilling down with the keyboard.
    $('chart').querySelectorAll('rect').forEach((bar,i)=>{
      const pressed=grouped[i].start===r?.start;
      bar.classList.toggle('selected',pressed);
      bar.setAttribute('aria-pressed',String(pressed));
    });
    renderDetails();
  }
  function renderChart() {
    $('tooltip').hidden=true;
    const host = $('chart'); const previous = host.querySelector('svg'); if (previous) previous.remove();
    const ns = 'http://www.w3.org/2000/svg';
    const canvasWidth = Math.max(280,host.clientWidth), narrow = canvasWidth < 560;
    const svg = document.createElementNS(ns,'svg'); svg.setAttribute('viewBox',`0 0 ${canvasWidth} 285`); svg.setAttribute('role','group'); svg.setAttribute('aria-label','Token 用量柱形图');
    const shape = (tag, attrs, content) => { const node = document.createElementNS(ns,tag); for (const [key, value] of Object.entries(attrs)) node.setAttribute(key,value); if (content != null) node.textContent = content; svg.append(node); return node; };
    const max = Math.max(4,...grouped.map(r => r.tokens ?? 0)), x0 = narrow ? 62 : 72, y0 = 244, height = 214, width = canvasWidth-x0-15, step = width / Math.max(1,grouped.length);
    for (let n = 0; n <= 4; n++) {
      const y = y0 - height*n/4; shape('line',{x1:x0,y1:y,x2:canvasWidth-15,y2:y,stroke:'#adb49e'});
      shape('text',{x:x0-12,y:y+4,'text-anchor':'end',class:'axis'},compact(max*n/4));
    }
    const labels=Math.min(grouped.length,narrow ? 4 : 8,Math.floor(width/(state.mode==='month' ? 65 : 49)));
    const ticks=new Set(Array.from({length:labels},(_,i)=>Math.round(i*(grouped.length-1)/Math.max(1,labels-1))));
    grouped.forEach((r,i) => {
      const known = A.valid(r.tokens), h = known ? Math.max(2,r.tokens/max*height) : 9;
      const selected = state.selected?.start === r.start;
      const style = !known ? 'missing' : r.reportedDays<r.expectedDays ? 'bar partial' : 'bar';
      const bar = shape('rect',{x:x0+i*step+step*.12,y:y0-h,width:step*.76,height:h,rx:Math.min(3,step*.12),class:style+(selected ? ' selected' : ''),tabindex:'0',role:'button','aria-pressed':String(selected),'aria-label':`${label(r)}，${known ? fmt(r.tokens) + ' token' : '未返回 token'}，已返回 ${r.reportedDays}/${r.expectedDays} 天`});
      const message = `${label(r)}\n${known ? fmt(r.tokens) + ' token' : '服务端未返回'}\n已返回 ${r.reportedDays}/${r.expectedDays} 天`;
      const title = document.createElementNS(ns,'title'); title.textContent = message; bar.append(title);
      bar.onclick = () => select(r); bar.onkeydown = e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); select(r); } };
      const tip = e => { const t = $('tooltip'); t.textContent = message; t.style.whiteSpace = 'pre-line'; t.hidden = false; const box = host.getBoundingClientRect(), b = bar.getBoundingClientRect(); t.style.left = Math.max(0,Math.min(box.width-230,(e.clientX || b.x)-box.x))+'px'; t.style.top = '12px'; };
      bar.onpointerenter = tip; bar.onfocus = tip; bar.onpointerleave = () => { $('tooltip').hidden = true; }; bar.onblur = bar.onpointerleave;
      if (ticks.has(i)) shape('text',{x:Math.min(canvasWidth-26,x0+i*step+step/2),y:270,'text-anchor':'middle',class:'axis'},state.mode === 'month' ? r.rangeStart.slice(0,7) : r.rangeStart.slice(5));
    });
    host.prepend(svg);
  }
  function renderPeriods() {
    const rows = [...grouped].reverse(), host = $('periodRows'); host.replaceChildren();
    pager('periodPager', rows.length, 10, 'periodPage', renderPeriods);
    for (const r of rows.slice(state.periodPage*10,state.periodPage*10+10)) {
      const tr = el('tr'), td = el('td'), b = el('button',label(r),'period-button'); b.onclick = () => select(r); td.append(b); tr.append(td);
      tr.append(el('td',fmt(r.tokens),'num'),el('td',`${r.reportedDays}/${r.expectedDays} 天`,'num'),el('td',cumulativeText(A.cumulativeQuota(D,r.rangeStart,r.rangeEnd,cycles)),'num'),el('td',r.quotaIncompatible ? '口径有变' : A.valid(r.quotaPoints) ? r.quotaPoints.toFixed(2) : '—','num')); host.append(tr);
    }
  }
  function renderTasks() {
    const [start,end] = bounds(), activity = D.activity, search=$('search').value.trim(), list = A.tasks(activity,start,end,search,records);
    text('taskScope', activity.updatedAt ? `${start} 至 ${end} · ${search ? '匹配 ' : '共 '}${list.length} 条${records ? '活动记录' : '最近活动'} · 更新于 ${time(activity.updatedAt)}${activity.truncated ? ' · 列表未完整返回' : ''}` : '本机任务尚未读取，下次成功采集后请重新打开分析页。');
    const host = $('tasks'); host.replaceChildren();
    pager('taskPager',list.length,10,'taskPage',renderTasks);
    if (!list.length) host.append(el('p',activity.updatedAt ? '此范围没有匹配的本机任务记录。' : '暂时没有可展示的工作记录。','empty'));
    for (const task of list.slice(state.taskPage*10,state.taskPage*10+10)) {
      const node = el('article',null,'task'), heading = el('h3',task.title), details = el('p',task.project + ' · 活动日期 ' + (task.date || task.updatedDay) + (task.archived ? ' · 已归档' : '') + (task.inferred || !records ? ' · 最近活动回填' : ''));
      details.title = task.cwd; node.append(heading,details);
      const expanded=el('details'), summary=el('summary','查看活动记录与备注'), memo=el('textarea'); memo.placeholder='补充这一天的工作说明'; memo.setAttribute('aria-label',task.title+'的工作备注'); memo.value=typeof notes[taskKey(task)] === 'string' ? notes[taskKey(task)] : '';
      expanded.append(summary,el('p','项目路径：'+(task.cwd || '无项目')),el('p','最近活动：'+time(task.updatedAt)),el('p','首次观察：'+time(task.firstObservedAt)),memo);
      if (task.id) { const original=el('a','在 Codex 打开原任务'); original.href='codex://threads/'+encodeURIComponent(task.id); expanded.append(original); }
      memo.oninput=() => { notes[taskKey(task)]=memo.value; try { localStorage.setItem(noteKey,JSON.stringify(notes)); text('noteStatus','备注已保存在当前浏览器；不写回程序历史，报告可选择包含备注。'); } catch (_) { text('noteStatus','备注仅在当前页面，请在关闭前选择包含备注导出报告。'); } };
      node.append(expanded); host.append(node);
    }
    const projects = $('projects'); projects.replaceChildren();
    const all = search ? A.tasks(activity,start,end,'',records) : list, groups = A.projects(all), max = Math.max(1,...groups.map(p => p.count));
    if (!groups.length) projects.append(el('p','此范围暂无项目记录。','empty'));
    for (const p of groups.slice(0,8)) { const item = el('div'), label = el('div',null,'project-label'); label.append(el('span',p.project),el('span',p.count+' 个任务 · '+p.activeDays+' 天')); item.title = p.cwd; const track = el('div',null,'track'), fill = el('div',null,'fill'); fill.style.width = p.count/max*100+'%'; track.append(fill); item.append(label,track); projects.append(item); }
    if (groups.length > 8) projects.append(el('small',`另有 ${groups.length-8} 个项目，可在工作记录中搜索查看`));
  }
  function renderSamples() {
    const [start,end] = bounds(), samples = D.hourlySamples.filter(r => r.date >= start && r.date <= end).sort((a,b) => b.at-a.at), host = $('sampleRows'); host.replaceChildren();
    pager('samplePager',samples.length,8,'samplePage',renderSamples);
    if (!samples.length) { const tr = el('tr'), td = el('td','这段时间没有每小时额度快照。新版首次成功保存后开始记录。','empty'); td.colSpan=4; tr.append(td); host.append(tr); }
    for (const r of samples.slice(state.samplePage*8,state.samplePage*8+8)) {
      const tr=el('tr'), percent=n=>A.valid(n) && n>=0 && n<=100 ? quotaPercent(n)+'%' : '—';
      tr.append(el('td',time(r.at)),el('td',percent(r.used),'num'),el('td',percent(r.shortUsedPercent),'num'),el('td',windowText(r.duration),'num'));
      host.append(tr);
    }
  }
  function renderDetails() {
    const [start,end] = bounds();
    text('selectionText',state.selected ? `已筛选 ${start===end ? start : start+' 至 '+end} 的工作记录与额度快照` : `${start} 至 ${end} · 只统计已返回的日期，缺失值显示为“—”`);
    $('clearSelection').hidden = !state.selected; renderTasks(); renderSamples();
  }
  function changeText(c) {
    if (c.current.expectedDays!==c.previous.expectedDays) return '两段天数不同，暂不比较';
    if (!c.complete) return '数据不完整，暂不比较';
    if (!A.valid(c.change)) return '上期为 0，无法计算变化率';
    if (c.change===0) return '与上期持平';
    const amount=Math.abs(c.change);
    return (c.change>0 ? '增加 ' : '减少 ')+(amount<0.05 ? '不足 0.1' : amount.toFixed(1))+'%';
  }
  function comparisonCard(title,c) {
    const box=el('div');
    box.append(el('h3',title),el('p',changeText(c),'change'));
    for (const [name,range,from,to] of [['本期',c.current,c.start,c.end],['上期',c.previous,c.previousStart,c.previousEnd]]) {
      box.append(el('p',name+' '+fmt(range.tokens)+' token'),
        el('small',`${from} 至 ${to} · 已返回 ${range.knownDays}/${range.expectedDays} 天`));
    }
    return box;
  }
  const highSummary=result=>result.comparableDays
    ? `可比较 ${result.comparableDays} 天，其中 ${result.highDays.length} 天达到此前 28 天中位数的 2 倍。`
    : '暂无可比较的日期。请检查用量是否已返回，以及此前 28 天是否有足够记录。';
  const highDetail=row=>`${row.date} · ${fmt(row.tokens)} token · 为此前 ${row.knownDays} 个有效日中位数（${row.baseline.toLocaleString('zh-CN')}）的 ${row.factor.toFixed(1)} 倍`;
  function renderInsights() {
    const start=$('start').value,end=$('end').value,result=A.insights(D.days,start,end),host=$('insights');
    host.replaceChildren(comparisonCard('本周与上周同期',result.week),comparisonCard('本月与上月同期',result.month));
    const mix=el('div'); mix.append(el('h3','所选范围日均用量'),el('p','按已返回天数计算','change'));
    for (const [name,group] of [['周一至周五',result.weekdays],['周六、周日',result.weekends]]) {
      mix.append(el('p',name+' '+fmt(group.average)+' token'),el('small',`已返回 ${group.knownDays}/${group.expectedDays} 天`));
    }
    host.append(mix);
    const high=$('highDays');
    high.replaceChildren(el('h3','高用量日期'),el('p',highSummary(result)+(result.highDays.length>10 ? ' 仅展示最近 10 天。' : '')),
      el('small','每一天都与此前 28 个自然日比较。至少需 7 天有数据，且中位数大于 0。'));
    for (const row of result.highDays.slice(-10).reverse()) {
      const button=el('button',highDetail(row));
      button.onclick=()=>select({start:A.period(row.date,state.mode),rangeStart:row.date,rangeEnd:row.date});
      high.append(button);
    }
  }
  function render() {
    const start = $('start').value, end = $('end').value;
    const invalid=!start || !end || start>end || start<'2000-01-01' || end>'2100-12-31';
    document.querySelectorAll('[data-mode]').forEach(button=>button.disabled=invalid);
    if (invalid) { text('rangeError','请填写 2000 至 2100 年之间的有效日期，开始日期不能晚于结束日期。以下仍为上次有效范围。'); $('rangeError').hidden=false; $('export').disabled=true; $('openReport').disabled=true; return; }
    $('rangeError').hidden=true; $('export').disabled=false; $('openReport').disabled=false; state.selected=null; state.periodPage=0; state.taskPage=0; state.samplePage=0;
    grouped = A.aggregate(D.days,state.mode,start,end); const sum = A.totals(D.days,start,end);
    text('total',fmt(sum.tokens)); text('average',fmt(sum.average)); text('peak',sum.peak ? fmt(sum.peak.tokens) : '—'); text('peakDay',sum.peak ? sum.peak.start : '暂无已返回日期');
    text('coverage',`已返回 ${sum.knownDays}/${sum.expectedDays} 天 · 未返回 ${sum.expectedDays-sum.knownDays} 天`);
    const sampled = D.days.filter(r => r.date >= start && r.date <= end && A.valid(r.firstAt) && A.valid(r.lastAt));
    text('quota',A.valid(sum.quotaPoints) ? sum.quotaPoints.toFixed(2)+' 百分点' : '—'); text('quotaNote',sum.quotaIncompatible ? '额度口径有变，不合计百分点；非全天用量' : `${sum.quotaDays} 天有采样 · ${sampled.length ? time(Math.min(...sampled.map(r=>r.firstAt)))+' 至 '+time(Math.max(...sampled.map(r=>r.lastAt))) : '尚无保存区间'} · 已保存的部分增长，非全天用量`);
    text('chartTitle',{day:'每日',week:'每周',month:'每月'}[state.mode]+' token 趋势');
    $('partialLegend').hidden=!grouped.some(r=>r.reportedDays>0 && r.reportedDays<r.expectedDays);
    state.resetPage=0; renderResetLedger(start,end); renderChart(); renderPeriods(); renderDetails(); renderInsights();
  }
  document.querySelectorAll('[data-mode]').forEach(button => { button.onclick = () => { state.mode=button.dataset.mode; document.querySelectorAll('[data-mode]').forEach(b => b.setAttribute('aria-pressed',String(b===button))); render(); }; });
  $('range').onchange = () => { preset(); render(); };
  for (const id of ['start','end']) $(id).onchange = () => { $('range').value='custom'; render(); };
  $('search').oninput = () => { state.taskPage=0; renderTasks(); };
  $('clearSelection').onclick = () => select(null);
  window.addEventListener('resize',renderChart);
  $('export').onclick = () => {
    const lines = [['周期开始','周期结束','服务端token','已返回日期数','范围天数','累计周额度百分比（至少_部分记录）','采样增长百分点（非全天用量）']];
    for (const r of grouped) lines.push([r.rangeStart,r.rangeEnd,r.tokens ?? '',r.reportedDays,r.expectedDays,A.cumulativeQuota(D,r.rangeStart,r.rangeEnd,cycles).points ?? '',r.quotaPoints ?? '']);
    const blob = new Blob(['\uFEFF'+lines.map(r => r.join(',')).join('\r\n')],{type:'text/csv;charset=utf-8'}), url=URL.createObjectURL(blob), link=el('a'); link.href=url; link.download=`CodexWeekly-${state.mode}-${$('start').value}-${$('end').value}.csv`; link.click(); setTimeout(() => URL.revokeObjectURL(url),1000);
  };
  function reportBounds() {
    const mode=$('reportMode').value,end=$('reportDate').value;
    if (mode !== 'range' && !/^\d{4}-\d{2}-\d{2}$/.test(end)) return ['',end];
    return mode === 'range' ? bounds() : [A.period(end,mode),end];
  }
  function makeReport() {
    const [start,end]=reportBounds(),host=$('reportPreview');
    $('reportDate').disabled=$('reportMode').value==='range';
    $('reportDate').closest('label').hidden=$('reportDate').disabled;
    const valid=start && end && start <= end && start >= '2000-01-01' && end <= '2100-12-31';
    $('reportError').hidden=!!valid; $('reportError').textContent=valid ? '' : '请选择有效的报告日期。'; $('printReport').disabled=!valid; $('downloadReport').disabled=!valid;
    if (!valid) { host.replaceChildren(); return; }
    const hidePaths=$('hidePaths').checked,hideTitles=$('hideTitles').checked,hideAccount=$('hideAccount').checked,includeNotes=$('includeNotes').checked;
    const title={week:'周报',month:'月报',range:'期间报告'}[$('reportMode').value],sum=A.totals(D.days,start,end),details=A.insights(D.days,start,end);
    host.replaceChildren(el('h1','CodexWeekly · '+title),el('p',`${start} 至 ${end}`),el('p','Token 按账户的服务端日期统计。额度和工作记录按本机日期归档。','report-meta'));
    const overview=el('section'),metrics=el('div',null,'report-summary');
    for (const [name,value,note] of [
      ['已返回 token 合计',sum.tokens,`已返回 ${sum.knownDays}/${sum.expectedDays} 天`],
      ['日均 token',sum.average,'仅按有数据的日期计算'],
      ['单日峰值',sum.peak?.tokens,sum.peak?.start || '暂无已返回日期']
    ]) {
      const item=el('div'); item.append(el('small',name),el('strong',fmt(value)),el('small',note)); metrics.append(item);
    }
    overview.append(metrics);
    if (!hideAccount) overview.append(el('p','账户服务端累计 token（全部历史） '+fmt(D.summary.lifetimeTokens)));
    host.append(overview);
    const savedQuota=A.quotaStatus(D,start,end),quotaSection=el('section'); quotaSection.append(el('h2','期间额度用量与末次快照'));
    const reportExcess=A.cumulativeExcess(D,start,end,cycles);
    quotaSection.append(el('p',A.valid(reportExcess.points)
      ? '期间累计 '+cumulativeText(reportExcess)+' · 与每日参照相比，'+excessText(reportExcess)
      : reportExcess.incompatible ? '期间有多种额度，无法合计。' : '记录不足，无法计算期间累计用量。'));
    if (A.valid(reportExcess.points)) quotaSection.append(el('p','100% 为一份周额度。采样可能漏记，累计值为下限。同期参照为 '+excessNote(reportExcess),'report-meta'));
    if (savedQuota) {
      const used=quotaPercent(savedQuota.used);
      quotaSection.append(el('p',`末次快照 · ${time(savedQuota.at)}${savedQuota.source==='cached' ? '（缓存）' : ''}`),
        el('p',`该周期已用 ${used}% · 剩余 ${100-used}% · ${windowText(savedQuota.duration)}`));
    } else quotaSection.append(el('p','所选期间没有可用的额度快照。'));
    if (start<=D.today && end>=D.today && A.valid(dailyQuota.value)) {
      quotaSection.append(el('p',D.today+' · '+dailyQuota.label.replace('今日','')+' '+dailyValue+'。'+dailyQuota.detail,'report-meta'));
    }
    host.append(quotaSection);
    const comparison=el('section'),cards=el('div',null,'insights'); comparison.append(el('h2','同期比较'));
    cards.append(comparisonCard('本周与上周同期',details.week),comparisonCard('本月与上月同期',details.month));
    comparison.append(cards,el('p',`所选期间日均 token · 周一至周五 ${fmt(details.weekdays.average)}（${details.weekdays.knownDays}/${details.weekdays.expectedDays} 天），周末 ${fmt(details.weekends.average)}（${details.weekends.knownDays}/${details.weekends.expectedDays} 天）。`)); host.append(comparison);
    const daily=el('section'),table=el('table'),thead=el('thead'),head=el('tr'),tbody=el('tbody');
    const growth=sum.quotaIncompatible ? '额度口径有变，不合计' : A.valid(sum.quotaPoints) ? sum.quotaPoints.toFixed(2)+' 个百分点' : '无有效记录';
    daily.append(el('h2','每日 Token 与采样增长'),el('p','采样增长合计 '+growth+'。只计同日快照间的增长，非全天用量。缺失值显示为“—”。','report-meta'));
    for (const h of ['日期','Token','采样增长（百分点）']) head.append(el('th',h));
    thead.append(head); table.append(thead,tbody);
    for (const r of A.aggregate(D.days,'day',start,end)) {
      const row=el('tr'); row.append(el('td',r.start),el('td',fmt(r.tokens)),el('td',r.quotaIncompatible ? '口径有变' : A.valid(r.quotaPoints) ? r.quotaPoints.toFixed(2) : '—')); tbody.append(row);
    }
    daily.append(table); host.append(daily);
    const high=el('section'); high.append(el('h2','高用量日期'),el('p',highSummary(details)),el('p','此前 28 天中至少需 7 天有数据，且中位数大于 0。','report-meta'));
    for (const row of details.highDays) high.append(el('p',highDetail(row)));
    host.append(high);
    const work=el('section'),list=A.tasks(D.activity,start,end,'',records);
    work.append(el('h2','每日工作记录'));
    if (list.length) {
      const dates=new Set(list.map(task=>task.date || task.updatedDay));
      work.append(el('p',`${dates.size} 天有记录，共 ${list.length} 条。同一任务可能跨天出现。`,'report-meta'));
    }
    list.forEach((task,index) => {
      const item=el('article',null,hideTitles && hidePaths ? 'task brief' : 'task');
      item.append(el('h3',`${task.date || task.updatedDay} · ${hideTitles ? '记录 '+(index+1) : task.title}`));
      const source=task.inferred || !records ? '最近活动回填' : '当日观察';
      item.append(el('p',hidePaths ? source : [task.project,task.cwd,source].filter(Boolean).join(' · ')));
      const memo=notes[taskKey(task)];
      if (includeNotes && typeof memo==='string' && memo.trim()) item.append(el('p',memo,'report-note'));
      work.append(item);
    });
    if (!list.length) work.append(el('p','此范围没有已保存的本机工作记录。')); host.append(work);
    host.append(el('p','仅包含本机观察到的活动，无法据此分摊 token。'+(D.activity.truncated ? '最近一次任务列表未完整返回。' : ''),'report-meta'),
      el('footer',`CodexWeekly · ${hidePaths && hideTitles && hideAccount ? '已隐藏标题、项目和账户累计信息' : '包含所选展示信息'}${includeNotes ? ' · 已选择包含备注' : ''} · ${new Date().toLocaleString('zh-CN',{hour12:false})}`));
  }
  function reportHTML() {
    const doc=document.implementation.createHTMLDocument($('reportPreview').querySelector('h1').textContent);
    const charset=doc.createElement('meta'); charset.setAttribute('charset','utf-8'); const viewport=doc.createElement('meta'); viewport.name='viewport'; viewport.content='width=device-width,initial-scale=1';
    const policy=doc.createElement('meta'); policy.httpEquiv='Content-Security-Policy'; policy.content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'";
    const style=doc.createElement('style'); style.textContent=document.querySelector('style').textContent+':root{color-scheme:light}body{background:white;max-width:1000px;margin:auto}.report{border-radius:0}'; doc.head.append(charset,viewport,policy,style); doc.body.append(doc.importNode($('reportPreview'),true));
    return '<!doctype html>\n'+doc.documentElement.outerHTML;
  }
  $('openReport').onclick=() => { $('reportDate').value=$('end').value; makeReport(); $('reportDialog').showModal(); };
  $('closeReport').onclick=() => { $('reportDialog').close(); document.body.classList.remove('printing'); };
  $('reportDialog').addEventListener('cancel',() => document.body.classList.remove('printing'));
  for (const id of ['reportMode','reportDate','hidePaths','hideTitles','hideAccount','includeNotes']) $(id).onchange=makeReport;
  $('printReport').onclick=() => {
    makeReport(); if (!$('reportError').hidden) return;
    const copy=$('reportPreview').cloneNode(true); copy.removeAttribute('id'); $('printCopy').replaceChildren(copy);
    $('reportDialog').close(); document.body.classList.add('printing'); window.print();
  };
  window.addEventListener('afterprint',() => { if (!document.body.classList.contains('printing')) return; document.body.classList.remove('printing'); $('printCopy').replaceChildren(); $('reportDialog').showModal(); });
  $('downloadReport').onclick=() => { makeReport(); if (!$('reportError').hidden) return; const url=URL.createObjectURL(new Blob([reportHTML()],{type:'text/html;charset=utf-8'})),link=el('a'); const [start,end]=reportBounds(); link.href=url; link.download=`CodexWeekly-${$('reportMode').value}-${start}-${end}.html`; link.click(); setTimeout(() => URL.revokeObjectURL(url),1000); };
  preset(); render();
})();

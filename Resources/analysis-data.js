'use strict';
const CWAnalysis = (() => {
  const valid = n => typeof n === 'number' && Number.isFinite(n);
  const WEEK = 604800, DAILY_REFERENCE = 100 / 7, RESET_TOLERANCE = 300, BASELINE_TOLERANCE = 600;
  const date = s => new Date(s + 'T00:00:00Z');
  const iso = d => d.toISOString().slice(0, 10);
  const addDays = (s, n) => { const d = date(s); d.setUTCDate(d.getUTCDate() + n); return iso(d); };
  function period(day, mode) {
    const d = date(day);
    if (mode === 'week') d.setUTCDate(d.getUTCDate() - (d.getUTCDay() + 6) % 7);
    if (mode === 'month') d.setUTCDate(1);
    return iso(d);
  }
  function periodEnd(start, mode) {
    if (mode === 'week') return addDays(start, 6);
    if (mode === 'month') { const d = date(start); d.setUTCMonth(d.getUTCMonth() + 1); d.setUTCDate(0); return iso(d); }
    return start;
  }
  function aggregate(days, mode, start, end) {
    if (!start || !end || start > end) return [];
    const rows = new Map(days.map(r => [r.date, r]));
    const groups = new Map();
    for (let day = start; day <= end; day = addDays(day, 1)) {
      const key = period(day, mode);
      if (!groups.has(key)) groups.set(key, {start: key, end: periodEnd(key, mode), rangeStart: day, rangeEnd: day, expectedDays: 0, reportedDays: 0, quotaDays: 0, tokens: null, quotaPoints: null, quotaIncompatible: false, windows: new Set()});
      const g = groups.get(key), r = rows.get(day);
      g.expectedDays++; g.rangeEnd = day;
      if (!r) continue;
      if (valid(r.tokens) && r.tokens >= 0) { g.tokens = (g.tokens ?? 0) + r.tokens; g.reportedDays++; }
      if (r.quotaChanged) g.quotaIncompatible = true;
      if (valid(r.observedQuotaPoints)) {
        g.quotaPoints = (g.quotaPoints ?? 0) + r.observedQuotaPoints; g.quotaDays++;
        g.windows.add(String(r.limitId) + ':' + String(r.longDurationMins));
      }
    }
    return [...groups.values()].map(g => {
      if (g.windows.size > 1) g.quotaIncompatible = true;
      if (g.quotaIncompatible) g.quotaPoints = null;
      delete g.windows;
      return g;
    });
  }
  function totals(days, start, end) {
    const all = aggregate(days, 'day', start, end);
    const known = all.filter(r => valid(r.tokens));
    const raw = days.filter(r => r.date >= start && r.date <= end);
    const quota = raw.filter(r => valid(r.observedQuotaPoints));
    const kinds = new Set(quota.map(r => String(r.limitId) + ':' + String(r.longDurationMins)));
    const incompatible = kinds.size > 1 || raw.some(r => r.quotaChanged);
    const sum = known.reduce((n, r) => n + r.tokens, 0);
    const peak = known.length ? known.reduce((a, b) => a.tokens >= b.tokens ? a : b) : null;
    return {tokens: known.length ? sum : null, average: known.length ? sum / known.length : null, knownDays: known.length, expectedDays: all.length, peak, quotaPoints: quota.length && !incompatible ? quota.reduce((n, r) => n + r.observedQuotaPoints, 0) : null, quotaDays: quota.length, quotaIncompatible: incompatible};
  }
  const tasks = (activity, start, end, search = '', records = null) => (records || activity.threads || []).filter(r => (r.date || r.updatedDay) >= start && (r.date || r.updatedDay) <= end && (!search || (r.title + ' ' + r.cwd).toLocaleLowerCase().includes(search.toLocaleLowerCase()))).sort((a, b) => b.updatedAt - a.updatedAt);
  function projects(rows) {
    const groups = new Map();
    for (const r of rows) { const key = r.cwd || ''; if (!groups.has(key)) groups.set(key, {project:r.project, cwd:key, ids:new Set(), dates:new Set()}); const group=groups.get(key); group.ids.add(r.id || r.title); group.dates.add(r.date || r.updatedDay); }
    return [...groups.values()].map(r => ({project:r.project,cwd:r.cwd,count:r.ids.size,activeDays:r.dates.size})).sort((a, b) => b.count - a.count);
  }
  function comparison(days, mode, end) {
    const start = period(end,mode), previousStart = mode === 'week' ? addDays(start,-7) : period(addDays(start,-1),'month');
    const length = Math.round((date(end)-date(start))/86400000), previousEnd = [addDays(previousStart,length),periodEnd(previousStart,mode)].sort()[0];
    const current = totals(days,start,end), previous = totals(days,previousStart,previousEnd);
    const complete = current.knownDays === current.expectedDays && previous.knownDays === previous.expectedDays && current.expectedDays === previous.expectedDays;
    const change = complete && previous.tokens > 0 ? (current.tokens-previous.tokens)/previous.tokens*100 : complete && current.tokens === 0 && previous.tokens === 0 ? 0 : null;
    return {start,end,previousStart,previousEnd,current,previous,complete,change};
  }
  function insights(days, start, end) {
    const rows = aggregate(days,'day',start,end), weekdays = {tokens:null,knownDays:0,expectedDays:0}, weekends = {...weekdays}, highDays = [];
    for (const r of rows) {
      const group = [0,6].includes(date(r.start).getUTCDay()) ? weekends : weekdays;
      group.expectedDays++; if (valid(r.tokens)) { group.tokens=(group.tokens ?? 0)+r.tokens; group.knownDays++; }
      const prior = days.filter(p => p.date >= addDays(r.start,-28) && p.date < r.start && valid(p.tokens) && p.tokens >= 0).map(p => p.tokens).sort((a,b) => a-b);
      if (prior.length < 7 || !valid(r.tokens)) continue;
      const middle = Math.floor(prior.length/2), baseline = prior.length%2 ? prior[middle] : (prior[middle-1]+prior[middle])/2;
      if (baseline > 0 && r.tokens >= baseline*2) highDays.push({date:r.start,tokens:r.tokens,baseline,factor:r.tokens/baseline,knownDays:prior.length});
    }
    for (const group of [weekdays,weekends]) group.average = group.knownDays ? group.tokens/group.knownDays : null;
    return {week:comparison(days,'week',end),month:comparison(days,'month',end),weekdays,weekends,highDays};
  }
  function collection(data, now) {
    const known = data.days.filter(r => valid(r.tokens) && r.tokens >= 0).map(r => r.date).sort();
    const samples = [...data.hourlySamples].sort((a,b) => a.at-b.at);
    const gaps = samples.slice(1).filter((r,i) => r.at-samples[i].at > 3900).length;
    const ageMinutes = valid(data.lastSavedAt) ? Math.max(0,Math.floor((now-data.lastSavedAt)/60)) : null;
    return {tokensThrough:known.at(-1) || null,gaps,ageMinutes,overdue:ageMinutes !== null && ageMinutes > 75};
  }
  function quotaStatus(data, start = null, end = null) {
    const historical = (data.days || []).filter(r => valid(r.lastUsedPercent)).map(r => ({used:r.lastUsedPercent,at:r.lastAt,date:r.date,duration:r.longDurationMins}));
    const candidates = [data.currentQuota,...(data.hourlySamples || []),...historical].filter(q => q && valid(q.used) && q.used >= 0 && q.used <= 100 && valid(q.at) && (!start || q.date >= start) && (!end || q.date <= end)).sort((a,b) => b.at-a.at);
    const q = candidates[0]; return q ? {...q,remaining:100-q.used,source:q.source || 'saved'} : null;
  }
  function quotaReadings(data) {
    const evidence=[];
    for (const row of data.days || []) {
      // The summary only stores the final meter and duration. Mixed days need the original hourly evidence.
      if (!row.quotaChanged) evidence.push({at:row.firstAt,used:row.firstUsedPercent,reset:row.firstReset,duration:row.longDurationMins,limitId:row.limitId,source:'daily'});
      const reset=valid(row.lastReset)?row.lastReset:!row.resetObserved&&!row.discontinuity&&!row.quotaChanged?row.firstReset:null;
      evidence.push({at:row.lastAt,used:row.lastUsedPercent,reset,duration:row.longDurationMins,limitId:row.limitId,source:'daily'});
    }
    for (const e of [...(data.resetEvents || []),...(data.legacyResetEvents || [])]) {
      if (!e || typeof e.limitId!=='string' || !valid(e.previousAt) || !valid(e.at) || !valid(e.observedAt) ||
          !(e.previousAt<e.at && e.at<=e.observedAt) || !valid(e.previousResetAt) || !valid(e.newResetAt) ||
          e.newResetAt<=e.previousResetAt || Math.abs(e.newResetAt-e.at-WEEK)>1) continue;
      evidence.push({at:e.previousAt,used:e.beforeUsed,reset:e.previousResetAt,duration:10080,limitId:e.limitId});
      evidence.push({at:e.observedAt,used:e.afterUsed,reset:e.newResetAt,duration:10080,limitId:e.limitId});
    }
    const unique=new Map();
    for (const q of [...(data.hourlySamples || []),...(data.sessionQuotaSamples || []),...(data.quotaBaselines || []),...(data.recentQuotaSamples || []),data.currentQuota,...evidence]) {
      if (!q || q.source==='cached' || !valid(q.at) || !valid(q.used) || q.used<0 || q.used>100 ||
          !valid(q.reset) || q.duration!==10080 || typeof q.limitId!=='string' ||
          q.reset-WEEK>q.at || q.at>=q.reset) continue;
      unique.set([q.limitId,q.at,q.reset,q.used].join(':'),q);
    }
    return [...unique.values()].sort((a,b)=>a.at-b.at || a.reset-b.reset);
  }
  function isQuotaReset(previous,q,peak=previous.used) {
    return previous.limitId===q.limitId && previous.duration===10080 && q.duration===10080 &&
      q.reset-previous.reset>RESET_TOLERANCE && q.reset-WEEK>=previous.at-RESET_TOLERANCE &&
      q.reset-WEEK<=q.at && (q.at>=previous.reset || peak>0 && (q.used<peak || q.reset-previous.reset>3900));
  }
  function quotaCycles(data) {
    const cycles=[],active=new Map();
    for (const q of quotaReadings(data)) {
      let current=active.get(q.limitId);
      let cycle=cycles.find(c=>c.limitId===q.limitId && c.aliases.some(r=>Math.abs(r-q.reset)<=RESET_TOLERANCE));
      if (cycle && cycle!==current && q.at>current.firstAt+RESET_TOLERANCE) continue;
      if (!cycle) {
        if (current && q.reset<current.reset-RESET_TOLERANCE) continue;
        if (!current || isQuotaReset(current.last,q,current.peak)) {
          cycle={limitId:q.limitId,reset:q.reset,initialReset:q.reset,start:q.reset-WEEK,
            firstAt:q.at,last:q,peak:0,aliases:[],samples:[]};
          cycles.push(cycle); active.set(q.limitId,cycle);
        } else cycle=current;
      }
      if (!cycle.aliases.includes(q.reset)) cycle.aliases.push(q.reset);
      cycle.samples.push(q); cycle.peak=Math.max(cycle.peak,q.used);
      if (q.at>=cycle.last.at) { cycle.last=q; cycle.reset=q.reset; }
    }
    return cycles;
  }
  function cumulativeQuota(data,start,end) {
    const from=new Date(start+'T00:00:00').getTime()/1000,to=new Date(addDays(end,1)+'T00:00:00').getTime()/1000;
    let points=0,known=false; const kinds=new Set();
    for (const cycle of quotaCycles(data)) {
      const rows=cycle.samples.filter(q=>q.at>=from && q.at<to);
      if (!rows.length) continue;
      kinds.add(cycle.limitId);
      if (cycle.start>=from && cycle.start<to) { points+=Math.max(...rows.map(q=>q.used)); known=true; }
      else if (rows.length>1) {
        points+=Math.max(0,Math.max(...rows.map(q=>q.used))-rows[0].used); known=true;
      }
    }
    return {points:kinds.size>1 ? null : known ? points : null,partial:true,incompatible:kinds.size>1};
  }
  function samplingGrowth(data,day,cycles=null) {
    const from=new Date(day+'T00:00:00').getTime()/1000,to=new Date(addDays(day,1)+'T00:00:00').getTime()/1000;
    const windows=new Set((data.hourlySamples || []).filter(q=>q && valid(q.at) && q.at>=from && q.at<to && valid(q.used) && q.used>=0 && q.used<=100).map(q=>q.limitId+':'+q.duration));
    cycles=cycles || quotaCycles({hourlySamples:data.hourlySamples || []});
    let points=0,count=0; const kinds=new Set();
    for (const cycle of cycles) {
      const rows=cycle.samples.filter(q=>q.at>=from && q.at<to);
      if (!rows.length) continue;
      kinds.add(cycle.limitId);
      const peak=Math.max(...rows.map(q=>q.used));
      points+=count && cycle.start>=from ? peak : Math.max(0,peak-rows[0].used);
      count+=rows.length;
    }
    const incompatible=kinds.size>1 || windows.size>1;
    return {points:incompatible ? null : count ? points : null,partial:true,incompatible};
  }
  function samplingGrowthByDay(data,days) {
    const cycles=quotaCycles({hourlySamples:data.hourlySamples || []});
    return Object.fromEntries(days.map(day=>[day,samplingGrowth(data,day,cycles)]));
  }
  function dailyQuotaStatus(data,quota,day=data.today) {
    const localDay=at=>{const d=new Date(at*1000);return `${d.getFullYear()}-${String(d.getMonth()+1).padStart(2,'0')}-${String(d.getDate()).padStart(2,'0')}`;};
    const partial={kind:'partial',label:'今日用量：部分记录',value:null,detail:'缺少零点附近读数或连续记录，不能计算完整今日用量。'};
    if (!quota || quota.source==='cached' || !valid(quota.at) || !valid(quota.used) || localDay(quota.at)!==day) return partial;
    const cycles=quotaCycles({...data,currentQuota:quota});
    const cycle=cycles.find(c=>c.limitId===quota.limitId && c.samples.some(q=>q.at===quota.at && q.reset===quota.reset));
    const start=cycle?cycle.start:quota.reset-quota.duration*60;
    if (valid(start) && start<=quota.at && quota.at<quota.reset && localDay(start)===day)
      return {kind:'reset_today',label:'今日重置后已用',value:quota.used,detail:'周期起点按统一周期划分及服务端日程推算；不含今日重置前用量。'};
    if (!cycle) return partial;
    const midnight=new Date(day+'T00:00:00').getTime()/1000;
    const baseline=[...cycle.samples].filter(q=>q.at<=quota.at && Math.abs(q.at-midnight)<=BASELINE_TOLERANCE)
      .sort((a,b)=>Math.abs(a.at-midnight)-Math.abs(b.at-midnight) || b.at-a.at)[0];
    if (!baseline) return partial;
    const readings=cycle.samples.filter(q=>q.at>=baseline.at && q.at<=quota.at);
    if (readings.some((q,i)=>i && q.at-readings[i-1].at>3900) || quota.at-readings.at(-1).at>3900) return partial;
    const basePeak=Math.max(...cycle.samples.filter(q=>q.at<=baseline.at).map(q=>q.used));
    const value=Math.max(0,Math.max(...readings.map(q=>q.used))-basePeak),exact=Math.abs(baseline.at-midnight)<0.001;
    return {kind:exact?'complete':'estimated',label:exact?'今日已用':'今日已用（约）',value,baselineAt:baseline.at,
      detail:exact?'从零点基线至本次读数的同周期连续增长。':`采用零点前后10分钟内最近读数（${new Date(baseline.at*1000).toLocaleTimeString('zh-CN',{hour12:false})}）估算；不等同精确全天用量。`};
  }
  function quotaGameStatus(data,quota,now) {
    const game={threshold:DAILY_REFERENCE,dailyValue:null,dailyGap:null,dailyKind:'partial',dailyLevel:'unknown',dailyText:'今日记录不全，暂不比较',delayDays:null,restoredPoints:null,costPoints:null,netPoints:null,originalResetAt:null,hypotheticalResetAt:null,modelLevel:'unknown',modelText:'如果现在重置：等待数据'};
    if (!quota || !valid(quota.at) || !valid(quota.used) || quota.source==='cached' || now-quota.at<0 || now-quota.at>3900) { game.dailyText='数据未更新，暂不比较';return game; }
    if (quota.duration!==10080) {game.dailyText='每日参照仅用于周额度';return game;}
    const daily=dailyQuotaStatus(data,quota); let {value,kind}=daily;
    if (!valid(value)) {
      const lower=cumulativeQuota({...data,currentQuota:quota},data.today,data.today);
      if (valid(lower.points) && lower.points>=DAILY_REFERENCE) {value=lower.points;kind='lower_bound';}
    }
    if (valid(value)) {
      const gap=value-DAILY_REFERENCE,scope=kind==='reset_today'?'今天重置后':kind==='lower_bound'?'今日已记录':kind==='estimated'?'今日估算':'今日';
      Object.assign(game,{dailyValue:value,dailyGap:gap,dailyKind:kind,dailyLevel:Math.abs(gap)<0.005?'even':gap>0?'above':kind==='complete'?'below':'fragment_below'});
      game.dailyText=Math.abs(gap)<0.005?`${scope}达到每日参照（100÷7）`:gap>0?`${scope}超过每日参照${kind==='lower_bound'?'至少':''} ${gap.toFixed(2)} 点`:`${scope}还差 ${(-gap).toFixed(2)} 点${kind==='complete'?'到每日参照':'，全天未知'}`;
    }
    if (valid(quota.reset)) {
      const next=quota.at+WEEK,delay=(next-quota.reset)/86400;
      if (quota.reset>now && delay>=0 && delay<=7) {
        const cost=delay*DAILY_REFERENCE,net=quota.used-cost;
        Object.assign(game,{delayDays:delay,restoredPoints:quota.used,costPoints:cost,netPoints:net,originalResetAt:quota.reset,hypotheticalResetAt:next,modelLevel:Math.abs(net)<0.005?'even':net>0?'gain':'loss'});
        game.modelText=`如果现在重置，相当于${net>=0?'多用':'少用'} ${(Math.abs(net)<0.005?0:Math.abs(net)).toFixed(2)}%`;
      }
    }
    return game;
  }
  function cumulativeExcess(data,start,end) {
    const through=data.today && end>data.today?data.today:end,usage=cumulativeQuota(data,start,through);
    const referenceDays=Math.max(0,Math.round((date(through)-date(start))/86400000)+1),referencePoints=referenceDays*DAILY_REFERENCE;
    return {...usage,referenceDays,referencePoints,netPoints:valid(usage.points)?usage.points-referencePoints:null};
  }
  function resetHistory(data) {
    const previous=new Map(),events=[];
    for (const cycle of quotaCycles(data)) {
      const p=previous.get(cycle.limitId); previous.set(cycle.limitId,cycle);
      if (!p) continue;
      const before=p.samples.filter(q=>q.at<cycle.start).sort((a,b)=>b.used-a.used || b.at-a.at)[0];
      const priorReset=before?before.reset:p.reset,delta=cycle.start-p.start;
      const days=delta/86400,known=before && cycle.firstAt-before.at<=3900 && days>0 && (days<=7 || Math.abs(delta-WEEK)<=RESET_TOLERANCE);
      const cost=days*DAILY_REFERENCE;
      events.push({id:cycle.limitId+':'+cycle.firstAt,limitId:cycle.limitId,at:cycle.start,
        date:localDateKey(cycle.start),observedAt:cycle.firstAt,previousAt:before?before.at:null,
        previousResetAt:priorReset,previousCycleAt:p.start,newResetAt:cycle.initialReset,beforeUsed:before?before.used:null,
        afterUsed:cycle.samples[0].used,threshold:DAILY_REFERENCE,kind:cycle.start<priorReset-RESET_TOLERANCE?'early':'scheduled',partial:true,
        detectedSource:cycle.samples[0].source || 'saved',status:known?'estimate':'unknown_gap',elapsedDays:known?days:null,costPoints:known?cost:null,
        netPoints:known?before.used-cost:null});
    }
    return events.sort((a,b)=>a.at-b.at);
  }
  function localDateKey(at) {
    const d=new Date(at*1000); return `${d.getFullYear()}-${String(d.getMonth()+1).padStart(2,'0')}-${String(d.getDate()).padStart(2,'0')}`;
  }
  function resetTotals(data,start,end) {
    const rows=resetHistory(data).filter(e=>e.date>=start && e.date<=end),known=rows.filter(e=>valid(e.netPoints));
    const incompatible=new Set(rows.map(e=>e.limitId)).size>1;
    return {count:rows.length,knownCount:known.length,unknownCount:rows.length-known.length,incompatible,
      netPoints:known.length&&!incompatible?known.reduce((n,e)=>n+e.netPoints,0):null};
  }
  return {valid,DAILY_REFERENCE,addDays,period,periodEnd,aggregate,totals,tasks,projects,comparison,insights,collection,
    quotaStatus,quotaReadings,isQuotaReset,quotaCycles,samplingGrowth,samplingGrowthByDay,dailyQuotaStatus,quotaGameStatus,cumulativeQuota,cumulativeExcess,resetHistory,resetTotals};
})();

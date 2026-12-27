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
  function tasks(activity,start,end,search='',records=null) {
    const query=search.trim().toLocaleLowerCase();
    return (records || activity.threads || []).filter(r=>{
      const day=r.date || r.updatedDay;
      return day>=start && day<=end && (!query || [r.title,r.project,r.cwd].join(' ').toLocaleLowerCase().includes(query));
    }).sort((a,b)=>b.updatedAt-a.updatedAt);
  }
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
    const change = complete && previous.tokens > 0 ? (current.tokens-previous.tokens)/previous.tokens*100 : null;
    return {start,end,previousStart,previousEnd,current,previous,complete,change};
  }
  function insights(days, start, end) {
    const rows = aggregate(days,'day',addDays(start,-28),end), weekdays = {tokens:null,knownDays:0,expectedDays:0}, weekends = {...weekdays}, highDays = [];
    let comparableDays=0;
    for (let i=28; i<rows.length; i++) {
      const r=rows[i];
      const group = [0,6].includes(date(r.start).getUTCDay()) ? weekends : weekdays;
      group.expectedDays++; if (valid(r.tokens)) { group.tokens=(group.tokens ?? 0)+r.tokens; group.knownDays++; }
      if (!valid(r.tokens)) continue;
      const prior = rows.slice(i-28,i).map(p => p.tokens).filter(valid).sort((a,b) => a-b);
      if (prior.length < 7) continue;
      const middle = Math.floor(prior.length/2), baseline = prior.length%2 ? prior[middle] : (prior[middle-1]+prior[middle])/2;
      if (baseline<=0) continue;
      comparableDays++;
      if (r.tokens >= baseline*2) highDays.push({date:r.start,tokens:r.tokens,baseline,factor:r.tokens/baseline,knownDays:prior.length});
    }
    for (const group of [weekdays,weekends]) group.average = group.knownDays ? group.tokens/group.knownDays : null;
    return {week:comparison(days,'week',end),month:comparison(days,'month',end),weekdays,weekends,highDays,comparableDays};
  }
  function collection(data, now) {
    const known = data.days.filter(r => valid(r.tokens) && r.tokens >= 0).map(r => r.date).sort();
    const samples = [...data.hourlySamples].sort((a,b) => a.at-b.at);
    const gaps = samples.slice(1).filter((r,i) => r.at-samples[i].at > 3900).length;
    const ageMinutes = valid(data.lastSavedAt) ? Math.max(0,Math.floor((now-data.lastSavedAt)/60)) : null;
    return {tokensThrough:known.at(-1) || null,gaps,ageMinutes,overdue:ageMinutes !== null && ageMinutes > 75};
  }
  function quotaStatus(data, start = null, end = null) {
    let latest=null;
    function consider(q) {
      if (!q || !valid(q.used) || q.used<0 || q.used>100 || !valid(q.at) || (latest && latest.at>=q.at)) return;
      const day=q.date || localDateKey(q.at);
      if ((!start || day>=start) && (!end || day<=end)) latest=q;
    }
    consider(data.currentQuota);
    for (const q of data.hourlySamples || []) consider(q);
    for (const r of data.days || []) consider({used:r.lastUsedPercent,at:r.lastAt,date:r.date,duration:r.longDurationMins,reset:r.lastReset,limitId:r.limitId});
    return latest ? {...latest,remaining:100-latest.used,source:latest.source || 'saved'} : null;
  }
  function quotaExpired(q,now) {
    return now<q.at || now-q.at>3900 || (valid(q.reset) && q.reset>0 && q.reset<=now);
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
    const rows=[];
    for (const source of [data.hourlySamples,data.sessionQuotaSamples,data.quotaBaselines,data.recentQuotaSamples,[data.currentQuota],evidence]) {
      for (const q of source || []) {
        if (!q || q.source==='cached' || !valid(q.at) || !valid(q.used) || q.used<0 || q.used>100 ||
            !valid(q.reset) || q.duration!==10080 || typeof q.limitId!=='string' ||
            q.reset-WEEK>q.at || q.at>=q.reset) continue;
        rows.push(q);
      }
    }
    // Put the higher counter first on ties. Identical evidence keeps its last source.
    rows.sort((a,b)=>a.at-b.at || a.reset-b.reset || b.used-a.used ||
      (a.limitId<b.limitId ? -1 : a.limitId>b.limitId ? 1 : 0));
    return rows.filter((q,i)=>{
      const next=rows[i+1];
      return !next || q.at!==next.at || q.reset!==next.reset || q.used!==next.used || q.limitId!==next.limitId;
    });
  }
  function isQuotaReset(previous,q,peak=previous.used) {
    return previous.limitId===q.limitId && previous.duration===10080 && q.duration===10080 &&
      q.reset-previous.reset>RESET_TOLERANCE && q.reset-WEEK>=previous.at-RESET_TOLERANCE &&
      q.reset-WEEK<=q.at && (q.at>=previous.reset || peak>0 && (q.used<peak || q.reset-previous.reset>3900));
  }
  function quotaCycles(data,readings=quotaReadings(data)) {
    const cycles=[],active=new Map();
    let last;
    for (const q of readings) {
      const current=active.get(q.limitId);
      // Consecutive readings usually have the exact same meter and schedule.
      const repeated=last && last.limitId===q.limitId && last.reset===q.reset;
      let cycle=repeated ? last : cycles.find(c=>c.limitId===q.limitId && c.aliases.some(r=>Math.abs(r-q.reset)<=RESET_TOLERANCE));
      if (cycle && cycle!==current && q.at>current.firstAt+RESET_TOLERANCE) continue;
      if (!cycle) {
        if (current && q.reset<current.reset-RESET_TOLERANCE) continue;
        if (!current || isQuotaReset(current.last,q,current.peak)) {
          cycle={limitId:q.limitId,reset:q.reset,initialReset:q.reset,start:q.reset-WEEK,
            firstAt:q.at,last:q,peak:0,aliases:[],samples:[]};
          cycles.push(cycle); active.set(q.limitId,cycle);
        } else cycle=current;
      }
      if (!repeated && !cycle.aliases.includes(q.reset)) cycle.aliases.push(q.reset);
      cycle.samples.push(q); cycle.peak=Math.max(cycle.peak,q.used);
      cycle.last=q; cycle.reset=q.reset; last=cycle;
    }
    return cycles;
  }
  function cumulativeQuota(data,start,end,cycles=quotaCycles(data)) {
    const from=new Date(start+'T00:00:00').getTime()/1000,to=new Date(addDays(end,1)+'T00:00:00').getTime()/1000;
    let points=0,known=false; const kinds=new Set();
    for (const cycle of cycles) {
      if (cycle.last.at<from || cycle.firstAt>=to) continue;
      let peak=0,baseline=0,firstAt=null,lastAt=null;
      for (const q of cycle.samples) {
        if (q.at>=to) break;
        peak=Math.max(peak,q.used);
        if (q.at<from) continue;
        firstAt ??= q.at;
        if (q.at===firstAt) baseline=peak;
        lastAt=q.at;
      }
      if (firstAt===null) continue;
      kinds.add(cycle.limitId);
      if (cycle.start>=from && cycle.start<to) { points+=peak; known=true; }
      else if (lastAt>firstAt) {
        // A recovery to a peak already reached before the range is not new usage.
        points+=peak-baseline; known=true;
      }
    }
    return {points:kinds.size>1 ? null : known ? points : null,partial:true,incompatible:kinds.size>1};
  }
  function samplingGrowth(data,day,cycles=null) {
    return samplingGrowthByDay(data,[day],cycles)[day];
  }
  function samplingGrowthByDay(data,days,cycles=null) {
    const results=Object.fromEntries(days.map(day=>[day,{points:null,partial:true,incompatible:false}]));
    const windows=new Map();
    for (const q of data.hourlySamples || []) {
      if (!q || q.source==='cached' || !valid(q.at) || !valid(q.used) || q.used<0 || q.used>100) continue;
      const day=localDateKey(q.at), previous=windows.get(day);
      if (!results[day]) continue;
      if (previous && (previous.limitId!==q.limitId || previous.duration!==q.duration)) results[day].incompatible=true;
      windows.set(day,q);
    }
    cycles=cycles || quotaCycles({hourlySamples:data.hourlySamples || []});
    for (const cycle of cycles) {
      let peak=0,previousDay;
      const started=localDateKey(cycle.start);
      for (const q of cycle.samples) {
        const day=localDateKey(q.at), row=results[day];
        if (row && !row.incompatible) {
          // Skip the day's opening balance, except after a confirmed same-day reset.
          if (day===previousDay || (row.points!==null && started===day)) row.points+=Math.max(0,q.used-peak);
          else row.points ??= 0;
        }
        previousDay=day;
        peak=Math.max(peak,q.used);
      }
    }
    return results;
  }
  function dailyQuotaStatus(data,quota,day=data.today,cycles=null) {
    const partial={kind:'partial',label:'今日用量：部分记录',value:null,detail:'缺少零点附近读数或连续记录，不能计算完整今日用量。'};
    if (!quota || quota.source==='cached' || !valid(quota.at) || !valid(quota.used) || quota.used<0 || quota.used>100 || localDateKey(quota.at)!==day) return partial;
    cycles=cycles || quotaCycles({...data,currentQuota:quota});
    const cycle=cycles.find(c=>c.limitId===quota.limitId && c.samples.some(q=>q.at===quota.at && q.reset===quota.reset));
    const start=cycle?cycle.start:quota.reset-quota.duration*60;
    if (valid(start) && start<=quota.at && quota.at<quota.reset && localDateKey(start)===day)
      return {kind:'reset_today',label:'今日重置后已用',value:quota.used,detail:'周期起点按统一周期划分及服务端日程推算；不含今日重置前用量。'};
    if (!cycle) return partial;
    const midnight=new Date(day+'T00:00:00').getTime()/1000;
    let baseline;
    for (const q of cycle.samples) {
      if (q.at>quota.at || q.at>midnight+BASELINE_TOLERANCE) break;
      const distance=Math.abs(q.at-midnight);
      if (distance<=BASELINE_TOLERANCE && (!baseline || distance<=Math.abs(baseline.at-midnight))) baseline=q;
    }
    if (!baseline) return partial;
    let basePeak=0,peak=0,last=baseline.at;
    for (const q of cycle.samples) {
      if (q.at>quota.at) break;
      if (q.at<=baseline.at) basePeak=Math.max(basePeak,q.used);
      else if (q.at-last>3900) return partial;
      peak=Math.max(peak,q.used); last=q.at;
    }
    const value=peak-basePeak,exact=Math.abs(baseline.at-midnight)<0.001;
    return {kind:exact?'complete':'estimated',label:exact?'今日已用':'今日已用（约）',value,baselineAt:baseline.at,
      detail:exact?'从零点基线至本次读数的同周期连续增长。':`采用零点前后10分钟内最近读数（${new Date(baseline.at*1000).toLocaleTimeString('zh-CN',{hour12:false})}）估算；不等同精确全天用量。`};
  }
  function quotaGameStatus(data,quota,now,cycles=null) {
    const game={threshold:DAILY_REFERENCE,dailyValue:null,dailyGap:null,dailyKind:'partial',dailyLevel:'unknown',dailyText:'今日记录不全，暂不比较',delayDays:null,restoredPoints:null,costPoints:null,netPoints:null,originalResetAt:null,hypotheticalResetAt:null,modelLevel:'unknown',modelText:'如果现在重置：等待数据'};
    if (!quota || !valid(quota.at) || !valid(quota.used) || quota.used<0 || quota.used>100 || quota.source==='cached' || quotaExpired(quota,now)) { game.dailyText='数据未更新，暂不比较';return game; }
    if (quota.duration!==10080) {game.dailyText='每日参照仅用于周额度';return game;}
    cycles=cycles || quotaCycles({...data,currentQuota:quota});
    const daily=dailyQuotaStatus(data,quota,data.today,cycles); let {value,kind}=daily;
    if (!valid(value)) {
      const lower=cumulativeQuota(data,data.today,data.today,cycles);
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
        game.modelText=game.modelLevel==='even' ? '如果现在重置，基本持平' : `如果现在重置，相当于${net>=0?'多用':'少用'} ${Math.abs(net).toFixed(2)}%`;
      }
    }
    return game;
  }
  function cumulativeExcess(data,start,end,cycles=quotaCycles(data)) {
    const through=data.today && end>data.today?data.today:end,usage=cumulativeQuota(data,start,through,cycles);
    const referenceDays=Math.max(0,Math.round((date(through)-date(start))/86400000)+1),referencePoints=referenceDays*DAILY_REFERENCE;
    return {...usage,referenceDays,referencePoints,netPoints:valid(usage.points)?usage.points-referencePoints:null};
  }
  function resetHistory(data,cycles=quotaCycles(data)) {
    const previous=new Map(),events=[];
    for (const cycle of cycles) {
      const p=previous.get(cycle.limitId); previous.set(cycle.limitId,cycle);
      if (!p) continue;
      let before;
      for (const q of p.samples) {
        if (q.at>=cycle.start) break;
        if (!before || q.used>=before.used) before=q;
      }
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
  function resetTotals(data,start,end,events=resetHistory(data)) {
    const rows=events.filter(e=>e.date>=start && e.date<=end),known=rows.filter(e=>valid(e.netPoints));
    const incompatible=new Set(rows.map(e=>e.limitId)).size>1;
    return {count:rows.length,knownCount:known.length,unknownCount:rows.length-known.length,incompatible,
      netPoints:known.length&&!incompatible?known.reduce((n,e)=>n+e.netPoints,0):null};
  }
  return {valid,DAILY_REFERENCE,addDays,localDateKey,period,periodEnd,aggregate,totals,tasks,projects,comparison,insights,collection,
    quotaStatus,quotaExpired,quotaReadings,isQuotaReset,quotaCycles,samplingGrowth,samplingGrowthByDay,dailyQuotaStatus,quotaGameStatus,cumulativeQuota,cumulativeExcess,resetHistory,resetTotals};
})();

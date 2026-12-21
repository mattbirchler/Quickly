extension PanelDraft {
    /// Only the escaped draft is interpolated. Both preview and launch use this page.
    static func page(_ json: String) -> String {
        #"""
        <!doctype html><meta charset="utf-8">
        <style>
        :root{color-scheme:light dark;--green:light-dark(#157443,#82dfaa);--blue:light-dark(#2958bc,#95baff);
          --amber:light-dark(#984900,#ffc171);--purple:light-dark(#7141be,#c9a7ff)}
        body{margin:0;height:100vh;box-sizing:border-box;display:flex;flex-direction:column;justify-content:center;
          align-items:center;gap:9px;padding:14px;background:light-dark(#fafafa,#222325);color:light-dark(#242527,#fafafa)}
        #title,#detail{max-width:100%;overflow:hidden;white-space:nowrap;text-overflow:ellipsis}
        #title{font-weight:600;font-size:15px}#detail{font-size:12px;opacity:.8}
        #value{color:var(--accent);font-size:clamp(26px,17vw,60px);font-weight:650;font-variant-numeric:tabular-nums;
          line-height:1.1;letter-spacing:-.04em;max-width:100%}
        button{border:0;padding:7px 14px;border-radius:9px;cursor:pointer;font-weight:600;background:light-dark(#e8e9ea,#393a3e)}
        button:first-child{color:light-dark(white,#171719);background:var(--accent)}
        button:active{opacity:.65}#actions{display:flex;gap:6px}svg{width:90%;height:35px;color:var(--accent)}
        </style>
        <div id="title"></div><div id="value"></div><svg viewBox="0 0 240 36" hidden style="display:none">
        <polyline stroke="currentColor" stroke-width="2" fill="none" stroke-linejoin="round"/></svg>
        <div id="detail"></div><div id="actions"></div>
        <script>
        const draft=\#(json), q=window.quickly, el=id=>document.getElementById(id)
        el('title').textContent=draft.title
        document.body.style.setProperty('--accent','var(--'+draft.accent+')')
        const button=(label,click)=>{
          const b=document.createElement('button'); b.textContent=label;b.onclick=click;el('actions').append(b);return b
        }
        function display(text) {
          el('value').textContent=text
          el('value').style.fontSize=''
          let size=parseFloat(getComputedStyle(el('value')).fontSize)
          while(el('value').scrollWidth>el('value').clientWidth && size>14)el('value').style.fontSize=(--size)+'px'
        }
        if(draft.kind==='timer'){
          const seconds=(q.args.minutes??draft.amount)*60
          let left=seconds,end=0,interval
          function draw(){
            if(end) left=Math.max(0,Math.ceil((end-Date.now())/1000))
            display([Math.floor(left/60),left%60].map(n=>String(n).padStart(2,'0')).join(':'))
            if(!left && end){
              end=0;clearInterval(interval);start.textContent='Restart';el('detail').textContent='Time’s up'
              if(!q.preview)q.notify('Time’s up','Glass')
            }
          }
          const start=button('Start',()=>{
            if(end){draw();if(!end)return;end=0;clearInterval(interval);start.textContent='Resume';return}
            if(!left)left=seconds
            end=Date.now()+left*1000;start.textContent='Pause';el('detail').textContent=''
            draw();interval=setInterval(draw,200)
          })
          button('Reset',()=>{clearInterval(interval);end=0;left=seconds;start.textContent='Start';el('detail').textContent='';draw()})
          draw()
          if(!q.preview && !q.isWidget)start.click()
        }else if(draft.kind==='counter'){
          const step=q.args.step??draft.amount
          let count=0
          button('+ '+step,()=>display(String(count+=step)))
          button('− '+step,()=>display(String(count-=step)))
          button('Reset',()=>display(String(count=0)));display('0')
        }else{
          const days=q.args.days??draft.amount
          async function refresh(){
            el('actions').replaceChildren();display('…');el('detail').textContent='';document.querySelector('svg').style.display='none'
            const demo=q.preview && draft.connection
            let values,periodTotal=false
            if(!draft.connection)values=draft.numbers.trim().split(/[,\s]+/).filter(Boolean).map(Number)
            else if(demo)values=Array.from({length:days},(_,i)=>20+(i*17)%23)
            else{
              const period=draft.path.includes('{days}')
              let result=await q.request('read',period?{days}:{})
              if(draft.field)for(const key of draft.field.split('.')){
                result=Array.isArray(result)?result.slice(-days).map(row=>row?.[key]):result?.[key]
              }
              if(typeof result==='number' && period){values=[result];periodTotal=true}
              else if(Array.isArray(result))values=result.slice(-days)
              else throw Error('Expected daily numbers or a period total')
            }
            values=values.slice(-days)
            if(!values.length||!values.every(x=>Number.isFinite(x)&&Math.abs(x)<1e90))throw Error('No valid daily numbers')
            const value=values.reduce((a,b)=>a+b,0).toLocaleString()
            display(value)
            const span=periodTotal?days:values.length
            const detail=(demo?'Sample · ':'')+span+(span===1?' day':' days')
            el('detail').textContent=detail
            if(draft.trend && values.length>1){
              const min=Math.min(...values),range=Math.max(...values)-min||1
              document.querySelector('svg').style.display='block'
              document.querySelector('polyline').setAttribute('points',values.map((n,i)=>(240*i/(values.length-1))+','+(33-30*(n-min)/range)).join(' '))
            }
            if(!q.preview){
              await q.widget({title:draft.title,value,detail,points:draft.trend?values:[]})
              if(!q.isWidget && !q.temporary)button('Pin to Home',()=>q.pinWidget())
            }
          }
          function load(){refresh().catch(error=>{
            if(q.isWidget)throw error
            display('—');el('detail').textContent=String(error.message||error);button('Retry',load)
          })}
          load()
        }
        </script>
        """#
    }
}

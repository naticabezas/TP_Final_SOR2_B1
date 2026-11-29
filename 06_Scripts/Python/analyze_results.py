#!/usr/bin/env python3
"""Procesamiento reproducible de la matriz TCP B1."""
import argparse
import csv
import json
import re
from pathlib import Path
import numpy as np
import pandas as pd
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from scipy.stats import t

SCENARIOS = ['E0','E1','E2','E3']
ALGOS = ['reno','cubic','bbr']

def require(condition, message):
    if not condition:
        raise ValueError(message)

def qdisc(path):
    result = {}
    pattern = r'qdisc (htb|netem) (\d+):[^\n]*\n\s*Sent (\d+) bytes (\d+) pkt \(dropped (\d+), overlimits (\d+)'
    for kind, handle, b, p, d, o in re.findall(pattern, path.read_text()):
        result[handle] = dict(bytes=int(b), packets=int(p), drops=int(d), overlimits=int(o))
    require(set(result)=={'1','10','20'}, f'Colas inesperadas: {path}')
    return result

def flow(path, algo, port, key, role):
    data = json.loads(path.read_text())
    require(not data.get('error'), f'Error iperf: {path}')
    start, end = data['start'], data['end']
    params = start['test_start']
    require(params['protocol']=='TCP' and params['num_streams']==1 and params['omit']==5 and params['duration']==30, f'Parámetros: {path}')
    require(end['sender_tcp_congestion']==algo, f'Algoritmo: {path}')
    conn, = start['connected']
    require(conn['remote_port']==port, f'Puerto: {path}')
    received = end['sum_received']
    goodput = received['bits_per_second']/1e6
    require(np.isfinite(goodput) and goodput>0 and received['seconds']>=29, f'Goodput inválido: {path}')
    rows = []
    for interval in data['intervals']:
        s, = interval['streams']
        if s.get('omitted',False):
            continue
        rows.append(dict(**key, role=role, flow_algorithm=algo, interval=len(rows)+1,
                         time_s=s['end'], duration_s=s['seconds'], sender_mbps=s['bits_per_second']/1e6,
                         rtt_ms=s['rtt']/1000, cwnd_kib=s['snd_cwnd']/1024,
                         rwnd_kib=s['snd_wnd']/1024, retransmissions=s['retransmits']))
    require(bool(rows), f'Sin intervalos: {path}')
    df = pd.DataFrame(rows)
    require(np.isfinite(df.select_dtypes(include='number')).all().all(), f'Métricas no finitas: {path}')
    metrics = dict(goodput_mbps=goodput, retransmissions=end['sum_sent']['retransmits'],
                   rtt_ms=df.rtt_ms.mean(), cwnd_kib=df.cwnd_kib.mean(),
                   rwnd_kib=df.rwnd_kib.mean(), sender_sd_mbps=df.sender_mbps.std(ddof=1),
                   intervals=len(rows), local_port=conn['local_port'])
    return metrics, rows

def ss_samples(path, port, algo, key, role, epoch):
    rows=[]; stamp=None; match=False
    for line in path.read_text().splitlines():
        if line.startswith('timestamp_epoch='):
            stamp=float(line.split('=',1)[1]); match=False
        elif re.match(r'^\s*\d+\s+\d+\s+',line):
            fields=line.split(); match=fields[2].endswith(f':{port}')
        elif match and line.strip():
            require(line.split()[0]==algo, f'Algoritmo ss: {path}')
            row=dict(**key, role=role, flow_algorithm=algo, elapsed_s=stamp-epoch)
            for name, pattern in {'cwnd_segments':r'\bcwnd:(\d+)', 'rtt_ms':r'\brtt:([\d.]+)/', 'mss_bytes':r'\bmss:(\d+)', 'bbr_bw_bps':r'\bbw:([\d.]+)bps', 'bbr_mrtt_ms':r'\bmrtt:([\d.]+)', 'pacing_gain':r'\bpacing_gain:([\d.]+)', 'cwnd_gain':r'\bcwnd_gain:([\d.]+)'}.items():
                m=re.search(pattern,line); row[name]=float(m[1]) if m else np.nan
            rows.append(row); match=False
    require(bool(rows), f'Sin muestras de datos ss: {path}')
    return rows

def summarize(df, groups, metrics):
    rows=[]
    for keys, g in df.groupby(groups, sort=False):
        if not isinstance(keys,tuple): keys=(keys,)
        for metric in metrics:
            x=g[metric].dropna(); n=len(x); mean=x.mean(); sd=x.std(ddof=1)
            require(n==10, f'Cantidad inesperada: {keys}, {metric}: {n}')
            margin=t.ppf(.975,n-1)*sd/np.sqrt(n)
            rows.append(dict(zip(groups,keys),metric=metric,n=n,mean=mean,median=x.median(),sd=sd,minimum=x.min(),maximum=x.max(),cv_pct=100*sd/mean if mean else np.nan,ci95_low=mean-margin,ci95_high=mean+margin))
    return pd.DataFrame(rows)

def plots(df, series, summary, comp, out):
    def save(fig,name):
        fig.tight_layout(); fig.savefig(out/name,dpi=200); plt.close(fig)
    for metric,label,name in [('goodput_mbps','Goodput recibido (Mbps)','01_goodput.png'),('retransmissions','Retransmisiones TCP','02_retransmisiones.png'),('rtt_ms','RTT medio por ejecución (ms)','03_rtt.png'),('sender_sd_mbps','Desviación temporal de tasa emisora (Mbps)','04_variabilidad.png')]:
        fig,ax=plt.subplots(figsize=(9,5)); x=np.arange(4)
        for i,a in enumerate(ALGOS):
            s=summary[(summary.metric==metric)&(summary.algorithm==a)].set_index('scenario').loc[SCENARIOS]
            ax.bar(x+(i-1)*.25,s['mean'],.24,yerr=s.ci95_high-s['mean'],capsize=3,label=a.upper())
        ax.set_xticks(x,SCENARIOS); ax.set_ylabel(label); ax.legend(); ax.set_title('Media e IC del 95 % (n=10)'); save(fig,name)
    for scenario in SCENARIOS:
        fig,ax=plt.subplots(figsize=(9,5))
        for a in ALGOS:
            sub=series[(series.scenario==scenario)&(series.algorithm==a)&(series.role=='main')]
            # Cada línea fina es una ejecución; no se supone sincronización exacta.
            for i,(_,g) in enumerate(sub.groupby('repetition')):
                ax.plot(g.time_s,g.cwnd_kib,color=f'C{ALGOS.index(a)}',alpha=.28,label=a.upper() if i==0 else None)
        ax.set(xlabel='Tiempo efectivo (s)',ylabel='CWND (KiB)',title=f'{scenario}: evolución de CWND, diez ejecuciones por algoritmo'); ax.legend(); save(fig,f'05_cwnd_{scenario}.png')
    fig,ax=plt.subplots(figsize=(8,5)); means=comp.groupby('algorithm')[['goodput_mbps','competitor_goodput_mbps']].mean().loc[ALGOS]; means.plot.bar(stacked=True,ax=ax); ax.set_ylabel('Goodput medio (Mbps)'); ax.legend(['Principal','Competidor CUBIC']); save(fig,'06_competencia.png')
    fig,ax=plt.subplots(figsize=(8,5)); comp.boxplot(column='jain',by='algorithm',ax=ax); fig.suptitle(''); ax.set(title='E3: equidad entre flujos',ylabel='Índice de Jain',ylim=(.48,1.03)); save(fig,'07_equidad.png')
    fig,ax=plt.subplots(figsize=(9,5))
    for a in ALGOS:
        for i,s in enumerate(SCENARIOS):
            g=df[(df.algorithm==a)&(df.scenario==s)]; ax.scatter(g.rtt_ms,g.goodput_mbps,marker=['o','s','^','D'][i],color=f'C{ALGOS.index(a)}',label=f'{a.upper()} {s}',alpha=.75)
    ax.set(xlabel='RTT medio (ms)',ylabel='Goodput recibido (Mbps)'); ax.legend(ncol=3,fontsize=8); save(fig,'08_goodput_rtt.png')

def main():
    base=Path(__file__).resolve().parents[2]/'07_Resultados'
    parser=argparse.ArgumentParser(); parser.add_argument('--raw',type=Path,default=base/'Raw'); parser.add_argument('--processed',type=Path,default=base/'Processed'); parser.add_argument('--plots',type=Path,default=base/'Graficos'); args=parser.parse_args()
    raw=args.raw; manifest=pd.read_csv(raw/'manifest.csv',dtype={'repetition':str})
    expected={(s,a,f'{r:02d}') for s in SCENARIOS for a in ALGOS for r in range(1,11)}
    actual=set(zip(manifest.scenario,manifest.algorithm,manifest.repetition))
    require(len(manifest)==120 and actual==expected and set(manifest.order)==set(range(1,121)), 'Manifiesto inválido')
    rows=[]; series=[]; samples=[]
    for m in manifest.sort_values('order').itertuples(index=False):
        key=dict(order=m.order,scenario=m.scenario,algorithm=m.algorithm,repetition=m.repetition)
        p=raw/m.scenario/m.algorithm/f'rep_{m.repetition}'
        for name in ['completed.ok','metadata.txt','scenario_config.txt','qdisc_before.txt','qdisc_after.txt','tcp_main.txt']:
            require((p/name).stat().st_size>0,f'Archivo vacío: {p/name}')
        meta=dict(line.split('=',1) for line in (p/'metadata.txt').read_text().splitlines() if '=' in line)
        for k,v in key.items(): require(meta[k]==str(v),f'Metadato {k}: {p}')
        require(meta['mode']=='full' and all(meta[k]=='0' for k in ['main_exit_status','competitor_exit_status','monitor_exit_status']),f'Estado: {p}')
        main_metrics, intervals=flow(p/'iperf_main.json',m.algorithm,5201,key,'main'); series.extend(intervals)
        samples.extend(ss_samples(p/'tcp_main.txt',main_metrics['local_port'],m.algorithm,key,'main',float(meta['start_epoch'])))
        row=dict(**key,**main_metrics,kernel=meta['kernel'])
        before,after=qdisc(p/'qdisc_before.txt'),qdisc(p/'qdisc_after.txt')
        for name,h,c in [('forward_drops','10','drops'),('reverse_drops','20','drops'),('htb_overlimits','1','overlimits'),('forward_packets','10','packets')]:
            row[name]=after[h][c]-before[h][c]; require(row[name]>=0,f'Contador reiniciado: {p}')
        if m.scenario=='E3':
            c,intervals=flow(p/'iperf_competitor.json','cubic',5202,key,'competitor'); series.extend(intervals)
            samples.extend(ss_samples(p/'tcp_competitor.txt',c['local_port'],'cubic',key,'competitor',float(meta['start_epoch'])))
            row.update({f'competitor_{k}':v for k,v in c.items()}); g1,g2=row['goodput_mbps'],c['goodput_mbps']; total=g1+g2
            row.update(aggregate_mbps=total,main_share_pct=100*g1/total,jain=total**2/(2*(g1*g1+g2*g2)))
        rows.append(row)
        print(f"[{m.order}/120] {m.scenario} {m.algorithm} rep_{m.repetition}: {row['goodput_mbps']:.3f} Mbps")
    df=pd.DataFrame(rows); temporal=pd.DataFrame(series); ss=pd.DataFrame(samples); comp=df[df.scenario=='E3'].copy()
    metrics=['goodput_mbps','retransmissions','rtt_ms','cwnd_kib','rwnd_kib','sender_sd_mbps','forward_drops','reverse_drops','htb_overlimits']
    summary=summarize(df,['scenario','algorithm'],metrics)
    cs=summarize(comp,['algorithm'],['goodput_mbps','competitor_goodput_mbps','competitor_rtt_ms','aggregate_mbps','main_share_pct','jain'])
    args.processed.mkdir(parents=True,exist_ok=True); args.plots.mkdir(parents=True,exist_ok=True)
    for name,table in [('metricas_por_ejecucion',df),('series_temporales',temporal),('muestras_ss',ss),('estadisticas_resumen',summary),('competencia_E3',comp),('estadisticas_competencia',cs)]:
        table.to_csv(args.processed/f'{name}.csv',index=False)
    plots(df,temporal,summary,comp,args.plots)
    print('\n=== Resumen ==='); print(f'Ejecuciones: {len(df)} | Competencia: {len(comp)} | Intervalos: {len(temporal)} | Muestras ss: {len(ss)}')
    print(summary[summary.metric.isin(['goodput_mbps','rtt_ms','retransmissions'])].to_string(index=False,float_format=lambda x:f'{x:.3f}'))
    print('\n=== Competencia ==='); print(cs.to_string(index=False,float_format=lambda x:f'{x:.3f}'))
    print('=== Procesamiento finalizado correctamente ===')

if __name__=='__main__':
    main()

import { BarChart3 } from 'lucide-react';
import { useState } from 'react';
import { useSessao } from '../components/Layout';
import { Campo, Cartao, Estado, Kpi, Titulo, Vazio } from '../components/ui';
import { api } from '../lib/api';
import { moeda, rotulo } from '../lib/formato';
import { useCarregar } from '../lib/hooks';
import type { ErroApi } from '../lib/supabase';

const hoje = () => new Date().toISOString().slice(0, 10);
const diasAtras = (n: number) => new Date(Date.now() - n * 86400000).toISOString().slice(0, 10);
const pct = (a: number, b: number) => (b ? `${((100 * a) / b).toFixed(1).replace('.', ',')}%` : '—');

function Barra({ valor, max, rotulo: r }: { valor: number; max: number; rotulo: string }) {
  return (
    <span className="flex items-center gap-2" aria-label={r}>
      <span className="h-2.5 min-w-[2px] rounded-full bg-[#257de0]" style={{ width: `${max ? Math.max(2, (100 * valor) / max) : 0}%`, maxWidth: '10rem' }} />
      <span className="tabular-nums">{valor}</span>
    </span>
  );
}

// Desempenho de marketing: páginas, origens, campanhas (custo por lead e por matrícula) e envios. Substitui os relatórios do RD.
export function DesempenhoMarketing() {
  const { ies } = useSessao();
  const [p, setP] = useState({ desde: diasAtras(30), ate: hoje() });
  const r = useCarregar(() => api.marketing(ies!, p.desde, p.ate), [ies, p.desde, p.ate]);
  const d = r.dados;
  const leads = d?.origens.reduce((s, o) => s + o.leads, 0) ?? 0;
  const efet = d?.origens.reduce((s, o) => s + o.efetivadas, 0) ?? 0;
  const visitas = d?.paginas.reduce((s, x) => s + x.visitas, 0) ?? 0;
  const enviados = d ? Object.entries(d.envios).filter(([k]) => k.endsWith(':enviada')).reduce((s, [, v]) => s + v, 0) : 0;
  const maxLeads = Math.max(1, ...(d?.origens.map((o) => o.leads) ?? [1]));
  return (
    <>
      <Titulo titulo="Desempenho de marketing" subtitulo="Da visita à matrícula efetivada, por página, origem e campanha." />
      <div className="mb-4 flex flex-wrap items-end gap-2">
        <Campo rotulo="De"><input className="campo" type="date" value={p.desde} max={p.ate} onChange={(e) => setP({ ...p, desde: e.target.value })} /></Campo>
        <Campo rotulo="Até"><input className="campo" type="date" value={p.ate} min={p.desde} onChange={(e) => setP({ ...p, ate: e.target.value })} /></Campo>
      </div>
      {(r.erro as ErroApi | null)?.codigo === 'PGRST202' ? <Vazio texto="Disponível após a migração 38 do banco." /> : <Estado carregando={r.carregando && !d} erro={r.erro} />}
      {d && (
        <div className="space-y-4">
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <Kpi rotulo="Visitas às páginas" valor={String(visitas)} />
            <Kpi rotulo="Leads" valor={String(leads)} detalhe={visitas ? `${pct(d.paginas.reduce((s, x) => s + x.leads, 0), visitas)} das visitas viram lead` : undefined} />
            <Kpi rotulo="Matrículas efetivadas" valor={String(efet)} detalhe={`${pct(efet, leads)} dos leads do período`} destaque />
            <Kpi rotulo="Mensagens enviadas" valor={String(enviados)} detalhe={`${d.descadastros} descadastro(s)`} />
          </div>
          <Cartao titulo="Origem dos leads" icone={BarChart3}>
            {!d.origens.length ? <Vazio texto="Nenhum lead no período." /> : (
              <div className="tabela" tabIndex={0} role="region" aria-label="Origem dos leads"><table>
                <thead><tr><th>Origem</th><th>Leads</th><th>Pré-matrícula</th><th>Efetivadas</th><th>Conversão</th></tr></thead>
                <tbody>{d.origens.map((o) => (
                  <tr key={o.canal}><td>{o.canal}</td><td><Barra valor={o.leads} max={maxLeads} rotulo={`${o.leads} leads`} /></td><td>{o.pre_matriculas}</td><td>{o.efetivadas}</td><td>{pct(o.efetivadas, o.leads)}</td></tr>))}</tbody>
              </table></div>)}
          </Cartao>
          <div className="grid gap-4 xl:grid-cols-2">
            <Cartao titulo="Páginas de captação">
              {!d.paginas.length ? <Vazio texto="Nenhuma página." /> : (
                <div className="tabela" tabIndex={0} role="region" aria-label="Páginas de captação"><table>
                  <thead><tr><th>Página</th><th>Visitas</th><th>Leads</th><th>Conversão</th></tr></thead>
                  <tbody>{d.paginas.map((x) => <tr key={x.slug}><td>{x.titulo}<span className="nota block">/p/{x.slug}</span></td><td>{x.visitas}</td><td>{x.leads}</td><td>{pct(x.leads, x.visitas)}</td></tr>)}</tbody>
                </table></div>)}
            </Cartao>
            <Cartao titulo="Campanhas (custos lançados em Campanhas e custos)">
              {!d.campanhas.length ? <Vazio texto="Nenhuma campanha com leads ou custo no período." detalhe="Use o código da campanha como utm_campaign nos links." /> : (
                <div className="tabela" tabIndex={0} role="region" aria-label="Campanhas"><table>
                  <thead><tr><th>Campanha</th><th>Leads</th><th>Efetivadas</th><th>Custo</th><th>Por lead</th><th>Por matrícula</th></tr></thead>
                  <tbody>{d.campanhas.map((c) => (
                    <tr key={c.id}><td>{c.nome}<span className="nota block">{c.codigo} · {rotulo(c.canal)}</span></td><td>{c.leads}</td><td>{c.efetivadas}</td>
                      <td>{moeda(c.custo_centavos)}</td><td>{c.custo_por_lead == null ? '—' : moeda(c.custo_por_lead)}</td><td>{c.custo_por_matricula == null ? '—' : moeda(c.custo_por_matricula)}</td></tr>))}</tbody>
                </table></div>)}
            </Cartao>
          </div>
          <Cartao titulo="Envios no período">
            {!Object.keys(d.envios).length ? <Vazio texto="Nenhuma mensagem no período." /> : (
              <ul className="grid gap-1 text-sm sm:grid-cols-2 lg:grid-cols-3">{Object.entries(d.envios).sort().map(([k, v]) => {
                const [canal, st] = k.split(':'); return <li key={k}>{canal === 'email' ? 'E-mail' : canal === 'whatsapp' ? 'WhatsApp' : canal} · {rotulo(st)}: <strong>{v}</strong></li>; })}</ul>)}
            {Object.keys(d.eventos).length > 0 && <p className="nota mt-2">Eventos do provedor: {Object.entries(d.eventos).map(([k, v]) => `${v} ${k}`).join(' · ')}</p>}
          </Cartao>
        </div>)}
    </>
  );
}

import { Lightbulb, Trash2 } from 'lucide-react';
import { useState } from 'react';
import { api } from '../lib/api';
import { CATEGORIAS_OBJECAO } from '../lib/crm';
import { rotulo } from '../lib/formato';
import { useCarregar } from '../lib/hooks';
import { useSessao } from './Layout';
import { Aviso, Campo, Cartao, Kpi } from './ui';

const CATEGORIAS_TERMO = [...CATEGORIAS_OBJECAO, 'sinal_compra', 'desistencia', 'desconto'];

// Coach ao vivo para o gestor: uso nos últimos 30 dias, mensagens sem script (lacuna na biblioteca) e ajuste do léxico.
export function CoachResumoCartao({ fazer, enviando }: { fazer: (fn: () => Promise<string>) => Promise<void>; enviando: boolean }) {
  const { ies } = useSessao();
  const [recarga, setRecarga] = useState(0);
  const r = useCarregar(() => api.coachResumo(ies!), [ies, recarga]);
  const [cat, setCat] = useState('preco'); const [termo, setTermo] = useState(''); const [peso, setPeso] = useState('3');
  if (r.erro) return null; // sem a migração 44 (PGRST202) ou sem permissão: não mostra
  const d = r.dados;
  if (!d) return null;
  const salvar = (c: string, t: string, p: number | null) => fazer(async () => {
    await api.coachTermo(ies!, c, t, p); setRecarga((n) => n + 1);
    return p === null ? 'Termo removido.' : p === 0 ? 'Termo padrão desligado nesta instituição.' : 'Termo salvo: passa a valer na próxima consulta.';
  });
  return (
    <Cartao titulo="Coach ao vivo" icone={Lightbulb}>
      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <Kpi rotulo={`Consultas (${d.dias} dias)`} valor={String(d.consultas)} detalhe={`${d.equipe} da equipe · ${d.agente} do agente`} />
        <Kpi rotulo="Sugestão usada" valor={d.taxa_uso_pct === null ? '—' : `${d.taxa_uso_pct}%`} detalhe={`${d.escolhidas} de ${d.com_sugestao} com sugestão`} destaque />
        <Kpi rotulo="Sem script correspondente" valor={String(d.sem_correspondencia)} detalhe="Sinal de lacuna na biblioteca" />
        <Kpi rotulo="Alertas" valor={String(Object.values(d.alertas).reduce((a, n) => a + n, 0))}
          detalhe={`${d.alertas.desistencia ?? 0} desistência · ${d.alertas.sinal_compra ?? 0} sinal de compra · ${d.alertas.desconto ?? 0} desconto`} />
      </div>
      {d.por_categoria.length > 0 && (
        <p className="mt-3 text-sm"><strong>Objeções mais frequentes:</strong> {d.por_categoria.slice(0, 6).map((c) => `${rotulo(c.categoria)} (${c.consultas})`).join(' · ')}</p>)}
      <details className="mt-3">
        <summary className="cursor-pointer text-sm font-semibold text-marinho">Léxico do coach ({d.termos_padrao} termos padrão, {d.termos_proprios.length} próprios)</summary>
        <p className="nota mt-1">Acrescente palavras ou expressões que os candidatos da sua região usam. O termo casa pelo início da palavra (“barat” casa “barato”). Peso 0 desliga um termo padrão só nesta instituição.</p>
        <form className="mt-2 flex flex-wrap items-end gap-2" onSubmit={(e) => { e.preventDefault(); void salvar(cat, termo, Number(peso)).then(() => setTermo('')); }}>
          <Campo rotulo="Categoria"><select className="campo" value={cat} onChange={(e) => setCat(e.target.value)}>{CATEGORIAS_TERMO.map((c) => <option key={c} value={c}>{rotulo(c)}</option>)}</select></Campo>
          <Campo rotulo="Termo" className="grow"><input className="campo" required minLength={3} maxLength={60} value={termo} onChange={(e) => setTermo(e.target.value)} placeholder="Ex.: busão, salgadinho" /></Campo>
          <Campo rotulo="Peso"><select className="campo" value={peso} onChange={(e) => setPeso(e.target.value)}>{[0, 1, 2, 3, 4, 5].map((n) => <option key={n} value={n}>{n}</option>)}</select></Campo>
          <button className="btn btn-peq" disabled={enviando}>Salvar termo</button>
        </form>
        {d.termos_proprios.length > 0 && <ul className="mt-2 text-sm">{d.termos_proprios.map((t) => (
          <li key={t.id} className="flex items-center gap-2 border-b border-linha py-1">
            <span className="grow">{rotulo(t.categoria)}: <strong>{t.termo}</strong> · peso {t.peso}{t.peso === 0 && ' (desligado)'}</span>
            <button type="button" className="btn btn-fantasma btn-peq" aria-label={`Remover o termo ${t.termo}`} disabled={enviando} onClick={() => void salvar(t.categoria, t.termo, null)}>
              <Trash2 className="h-3.5 w-3.5" aria-hidden /></button>
          </li>))}</ul>}
      </details>
      <div className="mt-3"><Aviso>Versão 1: regra fixa, sem IA e sem envio externo; a mensagem do candidato não é guardada. Versão 2 com IA: desativada. {d.ia.motivo}</Aviso></div>
    </Cartao>
  );
}

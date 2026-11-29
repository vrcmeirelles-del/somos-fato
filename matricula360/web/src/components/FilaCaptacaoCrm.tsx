import { useState } from 'react';
import { filaCaptacao, type PrioridadeCaptacao } from '../lib/captacaoOperacional';
import { dataHora, rotulo } from '../lib/formato';
import type { Etapa, ItemOportunidade, Pagina } from '../lib/tipos';
import { Cartao, Chip, Vazio } from './ui';

const rotulos: Record<PrioridadeCaptacao, string> = {
  prazo: 'Prazo vencido', atribuicao: 'Sem responsável', primeiro: 'Primeiro contato',
  pendencia: 'Conferir validações', acompanhar: 'Acompanhar',
};
export function FilaCaptacaoCrm({ colunas, abrir, agora }: {
  colunas: [Etapa, Pagina<ItemOportunidade>][]; abrir: (id: number) => void; agora: number;
}) {
  const [filtro, setFiltro] = useState<PrioridadeCaptacao | 'todas'>('todas');
  const { linhas, total } = filaCaptacao(colunas, agora);
  const visiveis = filtro === 'todas' ? linhas : linhas.filter(l => l.prioridade === filtro);
  const parcial = linhas.length < total;
  return <Cartao titulo="Fila de captação">
    <p className="nota">Prioridades sugeridas para o atendimento. Nenhum contato é enviado por esta tela.</p>
    <div className="my-3 flex flex-wrap items-center gap-3">
      <label className="flex items-center gap-2 text-sm">Prioridade
        <select aria-label="Prioridade" className="campo" value={filtro} onChange={e => setFiltro(e.target.value as typeof filtro)}>
          <option value="todas">Todas</option>
          {Object.entries(rotulos).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
        </select>
      </label>
      <span className="nota" role="status">{visiveis.length} exibida(s) · {linhas.length} carregada(s) de {total} aberta(s)</span>
    </div>
    {parcial && <p className="nota mb-3">A prioridade cobre somente os registros carregados do funil (até 50 por etapa). Refine por curso ou período para analisar mais de perto.</p>}
    {!visiveis.length ? <Vazio texto="Nenhuma oportunidade neste recorte da fila." /> :
      <ul className="divide-y divide-linha">
        {visiveis.map(({ o, prioridade, vencimento }) => <li key={o.id} className="flex flex-wrap items-center gap-3 py-3">
          <div className="min-w-0 flex-1">
            <button className="text-left font-semibold text-tec hover:underline" onClick={() => abrir(o.id)} aria-label={`Abrir ficha de ${o.nome}`}>{o.nome}</button>
            <p className="nota">{o.curso}{o.turma ? ` · ${o.turma}` : ''} · {o.turno} · {o.coorte} · {rotulo(o.forma_ingresso)}</p>
            <p className="nota">{rotulo(o.etapa)} · {o.responsavel ?? 'Sem responsável'}{o.origem ? ` · Origem: ${o.origem}` : ''}</p>
          </div>
          <div className="flex flex-col items-start gap-1">
            <Chip tipo={prioridade === 'prazo' ? 'erro' : prioridade === 'atribuicao' ? 'pend' : undefined}>{rotulos[prioridade]}</Chip>
            {vencimento !== null && <span className="nota">Próxima tarefa: {dataHora(o.proxima_tarefa_em!)}</span>}
          </div>
        </li>)}
      </ul>}
  </Cartao>;
}

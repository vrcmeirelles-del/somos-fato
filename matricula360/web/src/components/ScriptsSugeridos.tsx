import { Copy } from 'lucide-react';
import { api } from '../lib/api';
import { rotulo } from '../lib/formato';
import { useCarregar } from '../lib/hooks';
import type { ErroApi } from '../lib/supabase';
import { useSessao } from './Layout';
import { ScriptCartao } from './ScriptCartao';

// Scripts da categoria escolhida, na ficha do candidato. "Usar e copiar" registra o uso (ligado à objeção) e copia o texto
// com o nome e o curso do candidato; os [colchetes] continuam para o atendente completar com a ficha oficial.
export function ScriptsSugeridos({ op, categoria, fazer, enviando }: { op: number; categoria: string; fazer: (fn: () => Promise<string>) => Promise<void>; enviando: boolean }) {
  const { ies } = useSessao();
  const r = useCarregar(() => api.scripts(ies!, categoria), [ies, categoria]);
  if ((r.erro as ErroApi | null)?.codigo === 'PGRST202' || r.erro) return null;
  const lista = (r.dados?.scripts ?? []).filter((s) => s.ativo).sort((a, b) => Number(b.aprovado) - Number(a.aprovado)).slice(0, 4);
  if (!lista.length) return null;
  return (
    <div className="mt-3">
      <p className="mb-1 text-xs font-semibold uppercase tracking-wide text-suave">Scripts para “{rotulo(categoria)}”</p>
      <div className="space-y-2">{lista.map((s) => (
        <ScriptCartao key={s.id} s={s} acoes={
          <button className="btn btn-sec btn-peq" disabled={enviando} onClick={() => void fazer(async () => {
            const x = await api.usarScript(op, s.id);
            try { await navigator.clipboard?.writeText(x.texto); } catch { /* sem área de transferência */ }
            return 'Texto copiado com o nome do candidato. Complete os [colchetes] com a ficha e, depois, marque a objeção como superada ou não.';
          })}><Copy className="h-3.5 w-3.5" aria-hidden />Usar e copiar</button>} />))}</div>
    </div>
  );
}

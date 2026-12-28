import { Clapperboard, Copy, Mail, MessageCircle } from 'lucide-react';
import { useState } from 'react';
import { api } from '../lib/api';
import { dataHora, rotulo } from '../lib/formato';
import { useCarregar } from '../lib/hooks';
import type { EnvioVideo, VideoDaOp } from '../lib/tipos';
import { Chip } from './ui';

type Fazer = (fn: () => Promise<string>) => Promise<void>;

export const TIPOS_VIDEO: Record<string, string> = {
  institucional: 'Institucional', processo_seletivo: 'Como ingressar', infraestrutura: 'Infraestrutura',
  curso: 'Apresentação do curso', coordenador: 'Coordenação do curso', depoimento: 'Depoimento',
};
export const duracao = (s: number | null) => (s ? `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}` : null);
// Link rastreável sem endereço público configurado vem relativo (/v#...): na cópia manual, completa com o endereço deste site.
export const linkCompleto = (x: EnvioVideo) => (x.link_relativo ? x.texto.replace(x.link, `${window.location.origin}${x.link}`) : x.texto);

// Vídeos na ficha do candidato: institucional e do curso, com situação (enviado, aberto) e envio por WhatsApp, e-mail ou cópia.
export function VideosNaFicha({ op, fazer, enviando }: { op: number; fazer: Fazer; enviando: boolean }) {
  const [recarga, setRecarga] = useState(0);
  const r = useCarregar(() => api.videosOp(op), [op, recarga]);
  if (r.erro || !r.dados) return null; // sem a migração 45 ou sem acesso: não mostra
  const d = r.dados;
  const aprovados = d.videos.filter((v) => v.aprovado);
  if (!aprovados.length) return null;
  const caixa = !d.link_rastreado || !!d.endereco_publico;
  const enviar = (v: VideoDaOp, canal: 'whatsapp' | 'email' | 'manual') => fazer(async () => {
    const x = await api.enviarVideo(op, v.id, canal);
    setRecarga((n) => n + 1);
    if (canal === 'manual') {
      try { await navigator.clipboard?.writeText(linkCompleto(x)); } catch { /* sem área de transferência */ }
      return 'Mensagem com o link do vídeo copiada. Cole na conversa com o candidato.';
    }
    return x.status === 'bloqueada' ? 'Envio bloqueado (descadastro ou contato inválido).'
      : x.status === 'simulada' ? 'Vídeo na caixa de saída em modo simulação: nada sai até o envio real ser ligado.' : 'Vídeo na caixa de saída para envio.';
  });
  return (
    <section aria-label="Vídeos para o candidato">
      <h3 className="mb-1.5 flex items-center gap-1.5 font-semibold text-marinho"><Clapperboard className="h-4 w-4 text-tec" aria-hidden />Vídeos para o candidato</h3>
      <ul className="space-y-2 text-sm">{aprovados.map((v) => (
        <li key={v.id} className="rounded-lg border border-linha bg-white p-2.5">
          <p className="font-medium text-marinho">{v.titulo}</p>
          <p className="mt-0.5 flex flex-wrap items-center gap-1 text-xs"><Chip tipo={v.do_curso ? 'tec' : undefined}>{TIPOS_VIDEO[v.tipo] ?? rotulo(v.tipo)}</Chip>
            {duracao(v.duracao_seg) && <span className="nota">{duracao(v.duracao_seg)}</span>}
            {v.enviado_em ? <Chip tipo="ok">enviado {dataHora(v.enviado_em)}</Chip> : <Chip>não enviado</Chip>}
            {v.aberto_em && <Chip tipo="ok">aberto {dataHora(v.aberto_em)}</Chip>}
            {v.enviado_em && !v.aberto_em && d.link_rastreado && <span className="nota">ainda não abriu</span>}</p>
          {d.pode_enviar && (
            <div className="mt-1.5 flex flex-wrap gap-1.5">
              <button type="button" className="btn btn-sec btn-peq" disabled={enviando} onClick={() => void enviar(v, 'manual')}><Copy className="h-3.5 w-3.5" aria-hidden />Copiar mensagem</button>
              {caixa && <button type="button" className="btn btn-sec btn-peq" disabled={enviando || !!d.bloqueios.whatsapp} title={d.bloqueios.whatsapp ?? undefined}
                onClick={() => void enviar(v, 'whatsapp')}><MessageCircle className="h-3.5 w-3.5" aria-hidden />WhatsApp</button>}
              {caixa && <button type="button" className="btn btn-sec btn-peq" disabled={enviando || !!d.bloqueios.email} title={d.bloqueios.email ?? undefined}
                onClick={() => void enviar(v, 'email')}><Mail className="h-3.5 w-3.5" aria-hidden />E-mail</button>}
            </div>)}
        </li>))}</ul>
      {!caixa && d.pode_enviar && <p className="nota mt-1">Para enviar pela caixa de saída, o gestor configura o endereço público do site na página Vídeos.</p>}
    </section>
  );
}

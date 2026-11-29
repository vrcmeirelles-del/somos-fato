import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { expect, it, vi } from 'vitest';
import { Crm } from './Crm';

const mocks = vi.hoisted(() => {
  const sessao = { ies: 1, estrutura: { etapas: ['novo', 'confirmado'], cursos: [], coortes: [], formas_ingresso: [] }, tem: () => false };
  return { sessao, oportunidades: vi.fn() };
});
vi.mock('../components/Layout', () => ({ useSessao: () => mocks.sessao }));
vi.mock('../lib/api', () => ({ api: { oportunidades: mocks.oportunidades }, temCrmAvancado: async () => true }));

it('troca do funil para a fila, abre a ficha existente e não reaproveita filas de outra IES', async () => {
  const w = globalThis as typeof globalThis & { IS_REACT_ACT_ENVIRONMENT?: boolean };
  w.IS_REACT_ACT_ENVIRONMENT = true;
  const div = document.createElement('div');
  const root = createRoot(div);
  const abrir = vi.fn();
  mocks.oportunidades.mockImplementation(async (ies: number, f: { etapa: string }) => ({
    itens: [{ id: f.etapa === 'novo' ? 1 : 2, nome: f.etapa === 'novo' ? `Fictício IES ${ies}` : 'Ingresso confirmado',
      etapa: f.etapa, curso: 'Direito', turno: 'noturno', coorte: '2027.1', forma_ingresso: 'transferencia',
      responsavel: 'Atendente fictício', ultima_interacao_em: null }],
    total: f.etapa === 'novo' ? 51 : 1, pagina: 1, por_pagina: 50,
  }));
  const clicar = async (nome: string) => act(async () => {
    const botao = [...div.querySelectorAll('button')].find(b => b.textContent?.trim() === nome);
    expect(botao).toBeDefined(); botao!.click();
  });
  try {
    await act(async () => { root.render(<Crm abrirDetalhe={abrir} versao={0} />); });
    expect(div.textContent).toContain('Ingresso confirmado');
    await clicar('Fila de captação');
    expect(div.textContent).not.toContain('Ingresso confirmado');
    expect(div.textContent).toContain('Primeiro contato');
    expect(div.textContent).toContain('1 carregada(s) de 51 aberta(s)');
    await clicar('Fictício IES 1');
    expect(abrir).toHaveBeenCalledWith(1);
    mocks.sessao.ies = 2;
    await act(async () => { root.render(<Crm abrirDetalhe={abrir} versao={0} />); });
    expect(div.textContent).not.toContain('Fictício IES 1');
    await clicar('Fila de captação');
    expect(div.textContent).toContain('Fictício IES 2');
  } finally {
    await act(async () => root.unmount());
    mocks.sessao.ies = 1;
    delete w.IS_REACT_ACT_ENVIRONMENT;
  }
});

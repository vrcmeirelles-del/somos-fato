import { act } from 'react';
import { createRoot } from 'react-dom/client';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { expect, it, vi } from 'vitest';
import { FormularioPublico, VitrineIngressos } from './Publico';

const mock = vi.hoisted(() => {
  const oferta = { id: 42, curso_id: 1, curso: 'Direito', turno: 'noturno', modalidade: 'presencial',
    campus: 'Centro', turma: 'Direito A', restantes: 1 };
  return { oferta, formulario: vi.fn(), inscrever: vi.fn() };
});
vi.mock('../lib/api', () => ({ publico: {
  iniciar: async () => undefined,
  vitrineIngresso: async () => ({ instituicao: 'Faculdade fictícia',
    ofertas: [{...mock.oferta, coorte: '2029.2', forma_ingresso:'transferencia', formulario:'transferencia-direito'}] }),
  formulario: mock.formulario,
  inscrever: mock.inscrever,
} }));

it('mostra vitrine e acerta o link e a turma pré-selecionada no formulário', async () => {
  const w = globalThis as typeof globalThis & { IS_REACT_ACT_ENVIRONMENT?: boolean };
  w.IS_REACT_ACT_ENVIRONMENT = true;
  const div = document.createElement('div');
  const root = createRoot(div);
  mock.formulario.mockResolvedValue({ instituicao: 'Faculdade fictícia', titulo: 'Transferência de Direito',
    coorte: '2029.2', forma_ingresso: 'transferencia', ofertas: [mock.oferta], cursos: [], versao_consentimento:1,
    texto_consentimento:'Termo da instituição' });
  try {
    await act(async () => { root.render(<MemoryRouter initialEntries={['/ingresso/faculdade-ficticia']} future={{ v7_startTransition:true, v7_relativeSplatPath:true }}><Routes>
      <Route path="/ingresso/:slug" element={<VitrineIngressos/>}/><Route path="/f/:slug" element={<FormularioPublico/>}/>
    </Routes></MemoryRouter>); });
    expect(div.textContent).toContain('Faculdade fictícia');
    const link = div.querySelector('a')!;
    expect(link.getAttribute('href')).toBe('/f/transferencia-direito?turma=42');
    await act(async () => link.click());
    expect(mock.formulario).toHaveBeenCalledWith('transferencia-direito');
    expect(div.querySelector('button[aria-pressed="true"]')?.textContent).toContain('Direito A');
    expect(div.querySelector('form')).not.toBeNull();
    expect(mock.inscrever).not.toHaveBeenCalled();
  } finally {
    await act(async () => root.unmount());
    delete w.IS_REACT_ACT_ENVIRONMENT;
  }
});

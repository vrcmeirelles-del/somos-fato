import {act} from 'react';
import {createRoot, type Root} from 'react-dom/client';
import {afterEach,beforeEach,describe,it,expect,vi} from 'vitest';
import type {FluxoEstudo} from '../lib/aproveitamento';
const mock=vi.hoisted(()=>({fluxo:vi.fn(),mover:vi.fn()}));
vi.mock('../lib/api',()=>({api:{fluxoAproveitamento:mock.fluxo,movimentarAproveitamento:mock.mover}}));
import {AproveitamentoNaFicha} from './AproveitamentoEstudos';
let root:Root, host:HTMLDivElement;
const base=():FluxoEstudo=>({aplicavel:true,pode_analisar:true,analise:null,ies_id:1,equipe_autorizavel:[],autoridades:[],historico:[],
 fluxo:{oportunidade_id:1,versao:2,status:'em_analise',dados:{pendencias:[]},atualizado_em:'2026-11-30'},
 permissoes:{triar:true,decidir:false,financeiro:false,autorizar:false,lancar:false,designar:false}});
beforeEach(()=>{Object.assign(globalThis,{IS_REACT_ACT_ENVIRONMENT:true});host=document.createElement('div');document.body.appendChild(host);root=createRoot(host);mock.fluxo.mockReset();mock.mover.mockReset();});
afterEach(()=>{act(()=>root.unmount());host.remove();});
async function render(d:FluxoEstudo){mock.fluxo.mockResolvedValue(d);await act(async()=>{root.render(<AproveitamentoNaFicha op={1} fazer={async fn=>{await fn();}} enviando={false}/>);});}
describe('protocolo na ficha',()=>{
 it('Secretaria prepara a análise mas decisão curricular fica desabilitada',async()=>{
  await render(base());const botao=[...host.querySelectorAll('button')].find(b=>b.textContent==='Confirmar parecer e período')!;
  expect(botao.closest('fieldset')?.disabled).toBe(true);
  expect(host.textContent).toContain('Data limite documental validada, se existente');
  expect((host.querySelector('input[type="date"]') as HTMLInputElement).value).toBe('');
 });
 it('intempestivo não oferece lançamento antes da autorização',async()=>{
  const d=base();d.fluxo!.status='aguardando_autorizacao';d.permissoes.lancar=true;
  await render(d);expect(host.textContent).not.toContain('Registrar lançamento realizado');
  const autorizar=[...host.querySelectorAll('button')].find(b=>b.textContent==='Autorizar lançamento desta análise')!;
  expect(autorizar.closest('fieldset')?.disabled).toBe(true);
 });
 it('mostra erro de consulta em vez de esconder a seção',async()=>{
  mock.fluxo.mockRejectedValue(new Error('Acesso indisponível'));
  await act(async()=>{root.render(<AproveitamentoNaFicha op={1} fazer={async()=>{}} enviando={false}/>);});
  expect(host.querySelector('[role="alert"]')?.textContent).toContain('Acesso indisponível');
  expect(host.textContent).toContain('Tentar novamente');
 });
});

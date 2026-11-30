-- Carga inicial (27/11/2026), feita direto no banco.
-- Acessos: Gustavo = aprovador (único que aprova); Sara = compras (cota, envia para aprovação, fecha a compra, paga);
-- Robô SharePoint = sem acesso. Os demais seguem o papel do app de Orçamento (líder = solicitante, gestor = consulta).
insert into cmp_acessos (usuario_id, papel)
select id, case nome when 'Gustavo' then 'aprovador' when 'Sara' then 'compras' else 'sem' end
from orc_usuarios where nome in ('Gustavo', 'Sara', 'Robô SharePoint')
on conflict (usuario_id) do update set papel = excluded.papel;

-- Quem paga no JML (dados das planilhas "Requisição de Compras")
insert into cmp_pagadores (id, predio_id, nome, origem, razao_social, cnpj, centro_custo, ordem) values
 ('jml-cond', 'jml', 'Condomínio', 'condominio', 'LUMINUS JARDINS', '43.193.877/0001-59', '2794', 1),
 ('jml-spe', 'jml', 'SPE', 'spe', 'SPE JFL JML747 EMPREENDIMENTO', '34.100.091/0001-59', 'OPR00291', 2)
on conflict (id) do nothing;

-- Finalidades = linhas de Manutenção 2026 do app de Orçamento (menos o rateio de obras), ligadas por orc_linha_id
insert into cmp_finalidades (pagador_id, nome, projeto, orc_linha_id, ordem)
select case when l.origem = 'spe' then 'jml-spe' else 'jml-cond' end,
  case when l.origem = 'spe' then upper(l.complemento) || case when l.regra_vertical like 'CAPEX%' then ' (CAPEX)' else ' (OPEX)' end
       else upper(l.complemento) || ' ' || upper(replace(l.secao, 'Manutenção ', '')) end,
  case when l.origem = 'spe' then split_part(l.finalidade, ' ', 1) else 'JML99982' end,
  l.id, l.ordem
from orc_linhas l
where l.predio_id = 'jml' and l.ano = 2026 and l.departamento = 'manutencao' and l.complemento not ilike '%rateio%';
-- Ajustes de nome feitos em seguida: UNIFORMES; MELHORIAS E OBRAS - UNIDADES (CAPEX); MELHORIAS/OBRAS GERAL|RESIDENCIAL;
-- projeto da SPE com sufixo OPEX/CAPEX (ex.: "JML99986 OPEX", como nas planilhas).

-- Orçamento do mês no app de compras (pedido do Gustavo em 02/12/2026): quem pede vê o orçado x gasto da finalidade.
-- Só LEITURA das tabelas do app de Orçamento (orc_linhas, orc_pagamentos, orc_condominio); logins e cadastros continuam separados.
-- cmp_finalidades.orc_linha_id aponta para a linha de referência (2026). Para outro ano, procura a linha equivalente
-- (mesmo prédio, departamento, seção e complemento) daquele ano.
alter table cmp_finalidades add column if not exists orc_linha_id bigint;

update cmp_finalidades f set orc_linha_id = m.l from (values
  (1, 1), (2, 2), (3, 3), (14, 118), (4, 4), (5, 5), (15, 119), (6, 6), (7, 7),
  (8, 8), (9, 9), (10, 10), (11, 11), (12, 12), (13, 116)) m(f, l)
where f.id = m.f;

-- Por finalidade: orçado do mês/ano, gasto do mês/ano (mesma regra do app de Orçamento) e pedidos aprovados no app de compras.
create or replace function cmp_orcamento(p_pin text, p_predio text, p_ano int, p_mes int) returns json
language plpgsql stable security definer set search_path = public as $$
declare u cmp_usuarios; ini timestamptz; fim timestamptz;
begin
  u := cmp__usuario(p_pin);
  perform cmp__predio(u, p_predio);
  ini := make_timestamptz(p_ano, p_mes, 1, 0, 0, 0, 'America/Sao_Paulo');
  fim := ini + interval '1 month';
  return coalesce((select json_agg(x) from (
    select f.id as finalidade_id, l.id as linha, l.fonte, l.orcado_mes, l.orcado_ano,
      case l.fonte
        when 'manual' then null
        when 'umuarama' then (select coalesce(sum(c.gasto), 0) from orc_condominio c where c.predio_id = l.predio_id and c.ano = p_ano and c.mes = p_mes
                               and c.bloco = l.regra_bloco and c.conta_chave = l.regra_conta)
        else (select coalesce(sum(pg.valor), 0) from orc_pagamentos pg where orc__casa(l, pg) and extract(month from pg.mes) = p_mes) end as gasto_mes,
      case l.fonte
        when 'manual' then l.realizado_manual
        when 'umuarama' then (select coalesce(sum(c.gasto), 0) from orc_condominio c where c.predio_id = l.predio_id and c.ano = p_ano
                               and c.bloco = l.regra_bloco and c.conta_chave = l.regra_conta)
        else (select coalesce(sum(pg.valor), 0) from orc_pagamentos pg where orc__casa(l, pg)) end as gasto_ano,
      -- dados do mês já chegaram? (Umuarama importa mês a mês; pagamentos SPE pela planilha)
      case l.fonte
        when 'umuarama' then exists (select 1 from orc_condominio c where c.predio_id = l.predio_id and c.ano = p_ano and c.mes = p_mes)
        when 'pagamentos' then true else false end as mes_importado,
      (select max(i.em) from orc_importacoes i where i.predio_id = l.predio_id and i.ano = p_ano
         and i.tipo = case l.fonte when 'umuarama' then 'umuarama' else 'pagamentos' end) as atualizado_em,
      -- pedidos deste app aprovados e ainda não pagos (o pago aparece no gasto quando o Orçamento importa)
      (select coalesce(sum(p.total_aprovado), 0) from cmp_pedidos p where p.finalidade_id = f.id and p.status in ('aprovado', 'comprado', 'recebido')) as comprometido,
      (select coalesce(sum(p.total_aprovado), 0) from cmp_pedidos p where p.finalidade_id = f.id and p.status in ('aprovado', 'comprado', 'recebido', 'pago')
         and p.aprovado_em >= ini and p.aprovado_em < fim) as aprovado_mes
    from cmp_finalidades f
    join cmp_pagadores g on g.id = f.pagador_id and g.predio_id = p_predio
    join orc_linhas l0 on l0.id = f.orc_linha_id
    join lateral (select * from orc_linhas l where l.predio_id = l0.predio_id and l.ano = p_ano and l.departamento = l0.departamento
                    and l.secao = l0.secao and l.complemento = l0.complemento and l.origem = l0.origem
                    and l.regra_vertical is not distinct from l0.regra_vertical order by (l.id = l0.id) desc, l.id limit 1) l on true
    where u.papel <> 'solicitante' or u.departamento is null or f.departamento = u.departamento
  ) x), '[]'::json);
end $$;

-- Compras separado do app de Orçamento (pedido do Gustavo em 27/11/2026):
-- * usuários e PINs próprios em cmp_usuarios (antes: orc_usuarios + cmp_acessos);
-- * sem painel de consumo do orçamento na aprovação (sai cmp_finalidades.orc_linha_id);
-- * finalidades e equipe cadastradas no próprio app (cmp_finalidades_listar/salvar, cmp_usuarios_listar/salvar).
-- Só continua usando gov_predios (lista de prédios, comum a todos os apps).

-- ---------- Limpeza das funções antigas (assinaturas com orc_usuarios) ----------
drop function if exists cmp_login(text), cmp_painel(text, text), cmp_pedido(text, bigint), cmp_salvar_pedido(text, text, jsonb),
  cmp_salvar_cotacao(text, bigint, jsonb), cmp_excluir_cotacao(text, bigint), cmp_acao(text, bigint, text, text, jsonb),
  cmp_anexar(text, bigint, jsonb), cmp_anexo(text, bigint), cmp_excluir_anexo(text, bigint),
  cmp__pedido(orc_usuarios, bigint), cmp__ve(orc_usuarios, cmp_pedidos), cmp__usuario(text), cmp__papel(orc_usuarios);

-- ---------- Usuários próprios ----------
create table if not exists cmp_usuarios (
  id uuid primary key default gen_random_uuid(),
  nome text not null,
  pin text not null unique check (pin ~ '^\d{4}$'),
  papel text not null check (papel in ('aprovador', 'compras', 'solicitante', 'leitura')),
  departamento text,                                 -- solicitante: vê só os pedidos deste departamento
  predio_id text references gov_predios(id),         -- nulo = todos os prédios
  ativo boolean not null default true,
  criado_em timestamptz not null default now()
);
alter table cmp_usuarios enable row level security;

alter table cmp_pedidos drop constraint if exists cmp_pedidos_solicitante_id_fkey;
alter table cmp_pedidos add constraint cmp_pedidos_solicitante_id_fkey foreign key (solicitante_id) references cmp_usuarios(id) on delete set null;
drop table if exists cmp_acessos;
alter table cmp_finalidades drop column if exists orc_linha_id;

-- Chave de comparação (sem acento, só letras e números)
create or replace function cmp__chave(t text) returns text
language sql immutable set search_path = public as $$
  select regexp_replace(translate(upper(coalesce(t, '')), 'ÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇ', 'AAAAAEEEEIIIIOOOOOUUUUC'), '[^A-Z0-9]', '', 'g')
$$;

-- ---------- Auxiliares ----------
create or replace function cmp__usuario(p_pin text) returns cmp_usuarios
language plpgsql stable security definer set search_path = public as $$
declare u cmp_usuarios;
begin
  select * into u from cmp_usuarios where pin = p_pin and ativo;
  if u.id is null then raise exception 'PIN inválido' using errcode = 'P0001'; end if;
  return u;
end $$;

create or replace function cmp__predio(u cmp_usuarios, p_predio text) returns void
language plpgsql stable set search_path = public as $$
begin
  if p_predio is null or not (u.predio_id is null or u.predio_id = p_predio) then
    raise exception 'Sem acesso a este prédio' using errcode = 'P0001';
  end if;
end $$;

create or replace function cmp__ve(u cmp_usuarios, p cmp_pedidos) returns boolean
language sql stable set search_path = public as $$
  select (u.predio_id is null or u.predio_id = p.predio_id)
     and (u.papel <> 'solicitante' or u.departamento is null or p.departamento = u.departamento)
$$;

create or replace function cmp__pedido(u cmp_usuarios, p_id bigint) returns cmp_pedidos
language plpgsql stable security definer set search_path = public as $$
declare p cmp_pedidos;
begin
  select * into p from cmp_pedidos where id = p_id;
  if p.id is null or not cmp__ve(u, p) then raise exception 'Pedido não encontrado' using errcode = 'P0001'; end if;
  return p;
end $$;

-- ---------- RPCs ----------
create or replace function cmp_login(p_pin text) returns json
language plpgsql stable security definer set search_path = public as $$
declare u cmp_usuarios;
begin
  perform pg_sleep(0.3);
  u := cmp__usuario(p_pin);
  return json_build_object('id', u.id, 'nome', u.nome, 'papel', u.papel, 'departamento', u.departamento, 'predio', u.predio_id,
    'predios', coalesce((select json_agg(json_build_object('id', id, 'nome', nome) order by ordem) from gov_predios
                         where ativo and (u.predio_id is null or id = u.predio_id)), '[]'::json));
end $$;

create or replace function cmp_painel(p_pin text, p_predio text) returns json
language plpgsql stable security definer set search_path = public as $$
declare u cmp_usuarios;
begin
  u := cmp__usuario(p_pin);
  perform cmp__predio(u, p_predio);
  return json_build_object(
    'pedidos', coalesce((select json_agg(x order by x.atualizado_em desc) from (
      select p.id, p.numero, p.departamento, p.titulo, p.status, p.urgente, p.pagador_id, p.finalidade_id, p.finalidade, p.solicitante,
             p.solicitante_id, p.criado_em, p.atualizado_em, p.aprovado_em, p.total_aprovado, p.cotacao_id,
             (select count(*) from cmp_itens i where i.pedido_id = p.id)::int as n_itens,
             (select string_agg(i.descricao, ' · ' order by i.ordem, i.id) from cmp_itens i where i.pedido_id = p.id) as itens,
             (select sum(i.valor_estimado * i.quantidade) from cmp_itens i where i.pedido_id = p.id) as estimado,
             (select count(*) from cmp_cotacoes c where c.pedido_id = p.id)::int as n_cot,
             (select min(cmp__total_cotacao(c.id)) from cmp_cotacoes c where c.pedido_id = p.id) as menor_cot,
             (select c.fornecedor from cmp_cotacoes c where c.id = p.cotacao_id) as fornecedor
      from cmp_pedidos p where p.predio_id = p_predio and cmp__ve(u, p)) x), '[]'::json),
    'pagadores', coalesce((select json_agg(g order by g.ordem) from cmp_pagadores g where g.predio_id = p_predio and g.ativo), '[]'::json),
    'finalidades', coalesce((select json_agg(f order by f.ordem, f.nome) from cmp_finalidades f
                             join cmp_pagadores g on g.id = f.pagador_id where g.predio_id = p_predio and f.ativo), '[]'::json),
    'fornecedores', coalesce((select json_agg(json_build_object('nome', nome, 'cnpj', cnpj, 'contato', contato) order by nome)
                              from cmp_fornecedores where predio_id = p_predio), '[]'::json),
    'catalogo', coalesce((select json_agg(c) from (
      select distinct on (cmp__chave(t.descricao)) t.descricao, t.unidade, t.valor_unit, t.fornecedor, t.data
      from (
        select i.descricao, i.unidade, pr.valor_unit, c.fornecedor, p.aprovado_em::date as data
        from cmp_pedidos p join cmp_itens i on i.pedido_id = p.id
        join cmp_cotacoes c on c.id = p.cotacao_id join cmp_precos pr on pr.cotacao_id = c.id and pr.item_id = i.id
        where p.predio_id = p_predio and p.status in ('aprovado', 'comprado', 'recebido', 'pago')
        union all
        select h.descricao, h.unidade, h.valor_unit, h.fornecedor, h.data from cmp_precos_hist h where h.predio_id = p_predio
      ) t where cmp__chave(t.descricao) <> ''
      order by cmp__chave(t.descricao), t.data desc nulls last) c), '[]'::json));
end $$;

create or replace function cmp_pedido(p_pin text, p_id bigint) returns json
language plpgsql stable security definer set search_path = public as $$
declare u cmp_usuarios; p cmp_pedidos;
begin
  u := cmp__usuario(p_pin);
  p := cmp__pedido(u, p_id);
  return json_build_object(
    'pedido', row_to_json(p),
    'itens', coalesce((select json_agg(i order by i.ordem, i.id) from cmp_itens i where i.pedido_id = p.id), '[]'::json),
    'cotacoes', coalesce((select json_agg(json_build_object('id', c.id, 'fornecedor', c.fornecedor, 'cnpj', c.cnpj, 'contato', c.contato,
        'frete', c.frete, 'prazo_entrega', c.prazo_entrega, 'forma_pagamento', c.forma_pagamento, 'obs', c.obs,
        'total', cmp__total_cotacao(c.id),
        'precos', coalesce((select json_object_agg(pr.item_id, pr.valor_unit) from cmp_precos pr where pr.cotacao_id = c.id), '{}'::json))
        order by c.id) from cmp_cotacoes c where c.pedido_id = p.id), '[]'::json),
    'anexos', coalesce((select json_agg(json_build_object('id', a.id, 'cotacao_id', a.cotacao_id, 'tipo', a.tipo, 'nome', a.nome, 'mime', a.mime,
        'tamanho', a.tamanho, 'por', a.por, 'em', a.em) order by a.id) from cmp_anexos a where a.pedido_id = p.id), '[]'::json),
    'eventos', coalesce((select json_agg(e order by e.em, e.id) from cmp_eventos e where e.pedido_id = p.id), '[]'::json));
end $$;

create or replace function cmp_salvar_pedido(p_pin text, p_predio text, p_ped jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare u cmp_usuarios; p cmp_pedidos; v_id bigint := (p_ped->>'id')::bigint; g cmp_pagadores; f cmp_finalidades;
        it jsonb; n int := 0; ids bigint[] := '{}'; iid bigint; sol boolean;
begin
  u := cmp__usuario(p_pin); sol := u.papel = 'solicitante';
  perform cmp__predio(u, p_predio);
  if u.papel = 'leitura' then raise exception 'Sem permissão' using errcode = 'P0001'; end if;
  if coalesce(trim(p_ped->>'titulo'), '') = '' then raise exception 'Dê um título ao pedido' using errcode = 'P0001'; end if;
  if v_id is null then
    insert into cmp_pedidos (predio_id, departamento, titulo, solicitante_id, solicitante)
    values (p_predio, coalesce(case when sol then u.departamento end, nullif(p_ped->>'departamento', ''), 'manutencao'), p_ped->>'titulo', u.id, u.nome)
    returning id into v_id;
    perform cmp__evento(v_id, 'criado', null, 'rascunho', null, u.nome);
  else
    p := cmp__pedido(u, v_id);
    if p.predio_id <> p_predio then raise exception 'Pedido não encontrado' using errcode = 'P0001'; end if;
    if sol and (p.status <> 'rascunho' or p.solicitante_id is distinct from u.id) then
      raise exception 'Este pedido já saiu do rascunho' using errcode = 'P0001'; end if;
    if p.status not in ('rascunho', 'cotacao', 'aprovacao', 'aprovado', 'comprado') then
      raise exception 'Pedido encerrado não pode ser editado' using errcode = 'P0001'; end if;
  end if;
  select * into p from cmp_pedidos where id = v_id;

  select * into g from cmp_pagadores where id = p_ped->>'pagador_id' and predio_id = p_predio;
  select * into f from cmp_finalidades where id = (p_ped->>'finalidade_id')::bigint and pagador_id = g.id;
  update cmp_pedidos set
    titulo = trim(p_ped->>'titulo'), urgente = coalesce((p_ped->>'urgente')::boolean, false), justificativa = nullif(trim(p_ped->>'justificativa'), ''),
    departamento = case when sol then departamento else coalesce(nullif(p_ped->>'departamento', ''), departamento) end,
    pagador_id = g.id, razao_social = g.razao_social, cnpj = g.cnpj, centro_custo = g.centro_custo,
    finalidade_id = f.id, finalidade = coalesce(f.nome, nullif(trim(p_ped->>'finalidade'), '')), projeto = coalesce(nullif(trim(p_ped->>'projeto'), ''), f.projeto),
    prazo_pagamento = case when sol then prazo_pagamento else nullif(trim(p_ped->>'prazo_pagamento'), '') end,
    forma_pagamento = case when sol then forma_pagamento else nullif(trim(p_ped->>'forma_pagamento'), '') end,
    prazo_entrega = case when sol then prazo_entrega else nullif(trim(p_ped->>'prazo_entrega'), '') end,
    frete = case when sol then frete else nullif(trim(p_ped->>'frete'), '') end,
    atualizado_em = now()
  where id = v_id;

  if p_ped ? 'itens' and p.status in ('rascunho', 'cotacao') then
    for it in select * from jsonb_array_elements(p_ped->'itens') loop
      continue when coalesce(trim(it->>'descricao'), '') = '';
      n := n + 1; iid := (it->>'id')::bigint;
      if iid is not null and exists (select 1 from cmp_itens where id = iid and pedido_id = v_id) then
        update cmp_itens set ordem = n, descricao = trim(it->>'descricao'), quantidade = coalesce((it->>'quantidade')::numeric, 1),
               unidade = coalesce(nullif(trim(it->>'unidade'), ''), 'unid'), valor_estimado = (it->>'valor_estimado')::numeric where id = iid;
      else
        insert into cmp_itens (pedido_id, ordem, descricao, quantidade, unidade, valor_estimado)
        values (v_id, n, trim(it->>'descricao'), coalesce((it->>'quantidade')::numeric, 1), coalesce(nullif(trim(it->>'unidade'), ''), 'unid'), (it->>'valor_estimado')::numeric)
        returning id into iid;
      end if;
      ids := ids || iid;
    end loop;
    delete from cmp_itens where pedido_id = v_id and not (id = any(ids));
  end if;
  return v_id;
end $$;

create or replace function cmp_salvar_cotacao(p_pin text, p_pedido bigint, p_cot jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare u cmp_usuarios; p cmp_pedidos; v_id bigint := (p_cot->>'id')::bigint; k text; v jsonb; nome text := trim(p_cot->>'fornecedor');
begin
  u := cmp__usuario(p_pin);
  if u.papel not in ('compras', 'aprovador') then raise exception 'Sem permissão' using errcode = 'P0001'; end if;
  p := cmp__pedido(u, p_pedido);
  if p.status not in ('cotacao', 'aprovacao') then raise exception 'O pedido não está em cotação' using errcode = 'P0001'; end if;
  if coalesce(nome, '') = '' then raise exception 'Informe o fornecedor' using errcode = 'P0001'; end if;
  if v_id is null then
    insert into cmp_cotacoes (pedido_id, fornecedor) values (p.id, nome) returning id into v_id;
  elsif not exists (select 1 from cmp_cotacoes where id = v_id and pedido_id = p.id) then
    raise exception 'Cotação não encontrada' using errcode = 'P0001';
  end if;
  update cmp_cotacoes set fornecedor = nome, cnpj = nullif(trim(p_cot->>'cnpj'), ''), contato = nullif(trim(p_cot->>'contato'), ''),
    frete = coalesce((p_cot->>'frete')::numeric, 0), prazo_entrega = nullif(trim(p_cot->>'prazo_entrega'), ''),
    forma_pagamento = nullif(trim(p_cot->>'forma_pagamento'), ''), obs = nullif(trim(p_cot->>'obs'), '')
  where id = v_id;
  delete from cmp_precos where cotacao_id = v_id;
  for k, v in select * from jsonb_each(coalesce(p_cot->'precos', '{}'::jsonb)) loop
    if exists (select 1 from cmp_itens where id = k::bigint and pedido_id = p.id) and jsonb_typeof(v) = 'number' then
      insert into cmp_precos (cotacao_id, item_id, valor_unit) values (v_id, k::bigint, (v #>> '{}')::numeric);
    end if;
  end loop;
  insert into cmp_fornecedores (predio_id, nome, chave, cnpj, contato) values (p.predio_id, nome, cmp__chave(nome), nullif(trim(p_cot->>'cnpj'), ''), nullif(trim(p_cot->>'contato'), ''))
  on conflict (predio_id, chave) do update set nome = excluded.nome, cnpj = coalesce(excluded.cnpj, cmp_fornecedores.cnpj),
    contato = coalesce(excluded.contato, cmp_fornecedores.contato), atualizado_em = now();
  update cmp_pedidos set atualizado_em = now() where id = p.id;
  return v_id;
end $$;

create or replace function cmp_excluir_cotacao(p_pin text, p_cot bigint) returns void
language plpgsql security definer set search_path = public as $$
declare u cmp_usuarios; p cmp_pedidos;
begin
  u := cmp__usuario(p_pin);
  if u.papel not in ('compras', 'aprovador') then raise exception 'Sem permissão' using errcode = 'P0001'; end if;
  p := cmp__pedido(u, (select pedido_id from cmp_cotacoes where id = p_cot));
  if p.status not in ('cotacao', 'aprovacao') then raise exception 'O pedido não está em cotação' using errcode = 'P0001'; end if;
  delete from cmp_cotacoes where id = p_cot;
end $$;

create or replace function cmp_acao(p_pin text, p_pedido bigint, p_acao text, p_comentario text default null, p_dados jsonb default '{}') returns text
language plpgsql security definer set search_path = public as $$
declare u cmp_usuarios; papel text; p cmp_pedidos; novo text; cot bigint; dono boolean;
begin
  u := cmp__usuario(p_pin); papel := u.papel;
  p := cmp__pedido(u, p_pedido);
  dono := p.solicitante_id = u.id;
  if papel = 'leitura' then raise exception 'Sem permissão' using errcode = 'P0001'; end if;

  if p_acao = 'enviar' and p.status = 'rascunho' and (dono or papel in ('compras', 'aprovador')) then
    if not exists (select 1 from cmp_itens where pedido_id = p.id) then raise exception 'Inclua pelo menos um item' using errcode = 'P0001'; end if;
    if p.pagador_id is null then raise exception 'Escolha quem paga (Condomínio ou SPE)' using errcode = 'P0001'; end if;
    novo := 'cotacao';
  elsif p_acao = 'pedir_aprovacao' and p.status = 'cotacao' and papel in ('compras', 'aprovador') then
    if not exists (select 1 from cmp_cotacoes where pedido_id = p.id) then raise exception 'Inclua pelo menos uma cotação' using errcode = 'P0001'; end if;
    novo := 'aprovacao';
  elsif p_acao = 'devolver' and p.status = 'aprovacao' and papel = 'aprovador' then
    novo := 'cotacao';
  elsif p_acao = 'devolver' and p.status = 'cotacao' and papel in ('compras', 'aprovador') then
    novo := 'rascunho';
  elsif p_acao = 'aprovar' and p.status = 'aprovacao' and papel = 'aprovador' then
    cot := (p_dados->>'cotacao_id')::bigint;
    if not exists (select 1 from cmp_cotacoes where id = cot and pedido_id = p.id) then raise exception 'Escolha a cotação aprovada' using errcode = 'P0001'; end if;
    update cmp_pedidos set cotacao_id = cot, total_aprovado = cmp__total_cotacao(cot), aprovado_em = now(),
      prazo_entrega = coalesce(prazo_entrega, (select prazo_entrega from cmp_cotacoes where id = cot)),
      forma_pagamento = coalesce(forma_pagamento, (select forma_pagamento from cmp_cotacoes where id = cot))
    where id = p.id;
    novo := 'aprovado';
  elsif p_acao = 'recusar' and p.status = 'aprovacao' and papel = 'aprovador' then
    novo := 'recusado';
  elsif p_acao = 'comprar' and p.status = 'aprovado' and papel in ('compras', 'aprovador') then
    novo := 'comprado';
  elsif p_acao = 'receber' and p.status = 'comprado' then
    update cmp_pedidos set nf = coalesce(nullif(trim(p_dados->>'nf'), ''), nf), recebido_ok = coalesce((p_dados->>'ok')::boolean, true) where id = p.id;
    novo := 'recebido';
  elsif p_acao = 'pagar' and p.status = 'recebido' and papel in ('compras', 'aprovador') then
    update cmp_pedidos set pago_em = now() where id = p.id;
    novo := 'pago';
  elsif p_acao = 'cancelar' and p.status in ('rascunho', 'cotacao', 'aprovacao', 'aprovado')
        and (papel in ('compras', 'aprovador') or (dono and p.status = 'rascunho')) then
    novo := 'cancelado';
  elsif p_acao = 'comentar' then
    if coalesce(trim(p_comentario), '') = '' then raise exception 'Escreva o comentário' using errcode = 'P0001'; end if;
    perform cmp__evento(p.id, 'comentario', null, null, p_comentario, u.nome);
    update cmp_pedidos set atualizado_em = now() where id = p.id;
    return p.status;
  else
    raise exception 'Ação não permitida nesta etapa' using errcode = 'P0001';
  end if;

  if p_acao in ('devolver', 'recusar', 'cancelar') and coalesce(trim(p_comentario), '') = '' then
    raise exception 'Explique o motivo no comentário' using errcode = 'P0001';
  end if;
  update cmp_pedidos set status = novo, atualizado_em = now() where id = p.id;
  perform cmp__evento(p.id, p_acao, p.status, novo, p_comentario, u.nome);
  return novo;
end $$;

create or replace function cmp_anexar(p_pin text, p_pedido bigint, p_anexo jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare u cmp_usuarios; p cmp_pedidos; v_id bigint; c text := p_anexo->>'conteudo';
begin
  u := cmp__usuario(p_pin);
  if u.papel = 'leitura' then raise exception 'Sem permissão' using errcode = 'P0001'; end if;
  p := cmp__pedido(u, p_pedido);
  if length(c) > 8500000 then raise exception 'Arquivo grande demais (máx. 6 MB)' using errcode = 'P0001'; end if;
  insert into cmp_anexos (pedido_id, cotacao_id, tipo, nome, mime, tamanho, conteudo, por)
  values (p.id, (select id from cmp_cotacoes where id = (p_anexo->>'cotacao_id')::bigint and pedido_id = p.id),
          coalesce(p_anexo->>'tipo', 'outro'), coalesce(p_anexo->>'nome', 'arquivo'), coalesce(p_anexo->>'mime', 'application/octet-stream'),
          (length(c) * 3 / 4), c, u.nome)
  returning id into v_id;
  update cmp_pedidos set atualizado_em = now() where id = p.id;
  return v_id;
end $$;

create or replace function cmp_anexo(p_pin text, p_id bigint) returns json
language plpgsql stable security definer set search_path = public as $$
declare u cmp_usuarios; a cmp_anexos;
begin
  u := cmp__usuario(p_pin);
  select * into a from cmp_anexos where id = p_id;
  if a.id is null then raise exception 'Anexo não encontrado' using errcode = 'P0001'; end if;
  perform cmp__pedido(u, a.pedido_id);
  return json_build_object('nome', a.nome, 'mime', a.mime, 'conteudo', a.conteudo);
end $$;

create or replace function cmp_excluir_anexo(p_pin text, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare u cmp_usuarios; a cmp_anexos;
begin
  u := cmp__usuario(p_pin);
  select * into a from cmp_anexos where id = p_id;
  if a.id is null then return; end if;
  perform cmp__pedido(u, a.pedido_id);
  if u.papel not in ('compras', 'aprovador') and a.por is distinct from u.nome then
    raise exception 'Só quem anexou pode excluir' using errcode = 'P0001'; end if;
  delete from cmp_anexos where id = p_id;
end $$;

-- ---------- Cadastros ----------
-- Finalidades (compras e aprovador)
create or replace function cmp_finalidades_listar(p_pin text, p_predio text) returns json
language plpgsql stable security definer set search_path = public as $$
declare u cmp_usuarios;
begin
  u := cmp__usuario(p_pin);
  if u.papel not in ('compras', 'aprovador') then raise exception 'Sem permissão' using errcode = 'P0001'; end if;
  perform cmp__predio(u, p_predio);
  return coalesce((select json_agg(f order by f.pagador_id, f.ativo desc, f.ordem, f.nome) from cmp_finalidades f
          join cmp_pagadores g on g.id = f.pagador_id where g.predio_id = p_predio), '[]'::json);
end $$;

create or replace function cmp_salvar_finalidade(p_pin text, p_predio text, p_fin jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare u cmp_usuarios; v_id bigint := (p_fin->>'id')::bigint;
begin
  u := cmp__usuario(p_pin);
  if u.papel not in ('compras', 'aprovador') then raise exception 'Sem permissão' using errcode = 'P0001'; end if;
  perform cmp__predio(u, p_predio);
  if not exists (select 1 from cmp_pagadores where id = p_fin->>'pagador_id' and predio_id = p_predio) then
    raise exception 'Escolha quem paga' using errcode = 'P0001'; end if;
  if coalesce(trim(p_fin->>'nome'), '') = '' then raise exception 'Dê um nome à finalidade' using errcode = 'P0001'; end if;
  if v_id is null then
    insert into cmp_finalidades (pagador_id, departamento, nome, projeto, ordem)
    values (p_fin->>'pagador_id', coalesce(nullif(p_fin->>'departamento', ''), 'manutencao'), upper(trim(p_fin->>'nome')), nullif(trim(p_fin->>'projeto'), ''),
            coalesce((select max(ordem) + 1 from cmp_finalidades where pagador_id = p_fin->>'pagador_id'), 0))
    returning id into v_id;
  else
    update cmp_finalidades f set pagador_id = p_fin->>'pagador_id', departamento = coalesce(nullif(p_fin->>'departamento', ''), f.departamento),
      nome = upper(trim(p_fin->>'nome')), projeto = nullif(trim(p_fin->>'projeto'), ''), ativo = coalesce((p_fin->>'ativo')::boolean, true)
    where f.id = v_id and f.pagador_id in (select id from cmp_pagadores where predio_id = p_predio);
    if not found then raise exception 'Finalidade não encontrada' using errcode = 'P0001'; end if;
  end if;
  return v_id;
end $$;

-- Equipe (só o aprovador)
create or replace function cmp_usuarios_listar(p_pin text) returns json
language plpgsql stable security definer set search_path = public as $$
declare u cmp_usuarios;
begin
  u := cmp__usuario(p_pin);
  if u.papel <> 'aprovador' then raise exception 'Sem permissão' using errcode = 'P0001'; end if;
  return coalesce((select json_agg(json_build_object('id', id, 'nome', nome, 'pin', pin, 'papel', papel, 'departamento', departamento,
                   'predio', predio_id, 'ativo', ativo) order by ativo desc, papel, nome)
         from cmp_usuarios where u.predio_id is null or predio_id = u.predio_id or predio_id is null), '[]'::json);
end $$;

create or replace function cmp_salvar_usuario(p_pin text, p_usuario jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare u cmp_usuarios; v_id uuid := (p_usuario->>'id')::uuid; v_papel text := p_usuario->>'papel'; v_predio text := nullif(p_usuario->>'predio', '');
begin
  u := cmp__usuario(p_pin);
  if u.papel <> 'aprovador' then raise exception 'Sem permissão' using errcode = 'P0001'; end if;
  if v_papel not in ('aprovador', 'compras', 'solicitante', 'leitura') then raise exception 'Papel inválido' using errcode = 'P0001'; end if;
  if coalesce(p_usuario->>'pin', '') !~ '^\d{4}$' then raise exception 'O PIN deve ter 4 números' using errcode = 'P0001'; end if;
  if coalesce(trim(p_usuario->>'nome'), '') = '' then raise exception 'Informe o nome' using errcode = 'P0001'; end if;
  if exists (select 1 from cmp_usuarios where pin = p_usuario->>'pin' and id is distinct from v_id) then
    raise exception 'Este PIN já está em uso' using errcode = 'P0001'; end if;
  if v_id = u.id and (v_papel <> 'aprovador' or not coalesce((p_usuario->>'ativo')::boolean, true)) then
    raise exception 'Você não pode tirar o seu próprio acesso de aprovador' using errcode = 'P0001'; end if;
  if v_id is null then
    insert into cmp_usuarios (nome, pin, papel, departamento, predio_id)
    values (trim(p_usuario->>'nome'), p_usuario->>'pin', v_papel, case when v_papel = 'solicitante' then coalesce(nullif(p_usuario->>'departamento', ''), 'manutencao') end, v_predio)
    returning id into v_id;
  else
    update cmp_usuarios set nome = trim(p_usuario->>'nome'), pin = p_usuario->>'pin', papel = v_papel,
      departamento = case when v_papel = 'solicitante' then coalesce(nullif(p_usuario->>'departamento', ''), 'manutencao') end,
      predio_id = v_predio, ativo = coalesce((p_usuario->>'ativo')::boolean, true)
    where id = v_id;
    if not found then raise exception 'Usuário não encontrado' using errcode = 'P0001'; end if;
  end if;
  return v_id;
end $$;

revoke all on function cmp__usuario(text), cmp__predio(cmp_usuarios, text), cmp__ve(cmp_usuarios, cmp_pedidos), cmp__pedido(cmp_usuarios, bigint),
  cmp__evento(bigint, text, text, text, text, text), cmp__total_cotacao(bigint) from public, anon, authenticated;

-- Carga da equipe (27/11/2026): Gustavo (aprovador, todos os prédios), Sara (compras, JML), Willian e Graciele (manutenção).
-- O PIN inicial do Gustavo é o mesmo que ele já usa; os demais foram sorteados no banco e aparecem na tela Equipe do app
-- (nenhum PIN fica neste arquivo). O Gustavo pode trocá-los por lá.

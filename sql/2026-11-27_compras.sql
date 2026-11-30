-- Compras JFL: pedidos de compra de manutenção (substitui as planilhas "Requisição de Compras").
-- Mesmo Supabase dos apps de governança e orçamento. Tabelas com prefixo cmp_.
-- Login: o mesmo PIN do app de Orçamento (orc_usuarios). O papel no app de compras vem de cmp_acessos
-- (sem linha: líder = solicitante, admin = compras, gestor = leitura).
-- Fluxo: rascunho → cotacao (Sara) → aprovacao (Gustavo) → aprovado → comprado → recebido → pago
--        (ou recusado / cancelado). Tudo pelas RPCs abaixo, que validam o PIN; RLS ligado e sem acesso direto.

-- ---------- Tabelas ----------
create table if not exists cmp_acessos (
  usuario_id uuid primary key references orc_usuarios(id) on delete cascade,
  papel text not null check (papel in ('aprovador', 'compras', 'solicitante', 'leitura', 'sem'))
);

-- Quem paga (razão social que vai no pedido)
create table if not exists cmp_pagadores (
  id text primary key,
  predio_id text not null references gov_predios(id),
  nome text not null,              -- curto, para a tela: "Condomínio", "SPE"
  origem text not null check (origem in ('condominio', 'spe')),
  razao_social text not null,
  cnpj text,
  centro_custo text,
  ordem int not null default 0,
  ativo boolean not null default true
);

create table if not exists cmp_finalidades (
  id bigserial primary key,
  pagador_id text not null references cmp_pagadores(id),
  departamento text not null default 'manutencao',
  nome text not null,
  projeto text,
  orc_linha_id bigint references orc_linhas(id) on delete set null, -- linha do app de Orçamento (para mostrar o consumo)
  ordem int not null default 0,
  ativo boolean not null default true
);

create table if not exists cmp_fornecedores (
  id bigserial primary key,
  predio_id text not null references gov_predios(id),
  nome text not null,
  chave text not null,
  cnpj text,
  contato text,
  atualizado_em timestamptz not null default now(),
  unique (predio_id, chave)
);

create sequence if not exists cmp_numero;
create table if not exists cmp_pedidos (
  id bigserial primary key,
  numero int not null default nextval('cmp_numero') unique,
  predio_id text not null references gov_predios(id),
  departamento text not null default 'manutencao',
  titulo text not null,
  status text not null default 'rascunho'
    check (status in ('rascunho', 'cotacao', 'aprovacao', 'aprovado', 'comprado', 'recebido', 'pago', 'recusado', 'cancelado')),
  urgente boolean not null default false,
  justificativa text,
  -- pagador: cópia no momento do pedido (mudanças no cadastro não alteram pedidos antigos)
  pagador_id text references cmp_pagadores(id),
  razao_social text, cnpj text, centro_custo text,
  finalidade_id bigint references cmp_finalidades(id) on delete set null,
  finalidade text, projeto text,
  -- condições (preenchidas pela compra; vão para o PDF)
  prazo_pagamento text, forma_pagamento text, prazo_entrega text, frete text,
  cotacao_id bigint,                 -- cotação aprovada
  total_aprovado numeric(14,2),
  nf text,
  recebido_ok boolean,
  solicitante_id uuid references orc_usuarios(id),
  solicitante text,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  aprovado_em timestamptz,
  pago_em timestamptz
);
create index if not exists cmp_pedidos_predio on cmp_pedidos (predio_id, status);

create table if not exists cmp_itens (
  id bigserial primary key,
  pedido_id bigint not null references cmp_pedidos(id) on delete cascade,
  ordem int not null default 0,
  descricao text not null,
  quantidade numeric(12,3) not null default 1,
  unidade text not null default 'unid'
);
create index if not exists cmp_itens_pedido on cmp_itens (pedido_id);

create table if not exists cmp_cotacoes (
  id bigserial primary key,
  pedido_id bigint not null references cmp_pedidos(id) on delete cascade,
  fornecedor text not null,
  cnpj text, contato text,
  frete numeric(14,2) not null default 0,
  prazo_entrega text, forma_pagamento text, obs text,
  criado_em timestamptz not null default now()
);
create index if not exists cmp_cotacoes_pedido on cmp_cotacoes (pedido_id);

create table if not exists cmp_precos (
  cotacao_id bigint not null references cmp_cotacoes(id) on delete cascade,
  item_id bigint not null references cmp_itens(id) on delete cascade,
  valor_unit numeric(14,2),
  primary key (cotacao_id, item_id)
);

create table if not exists cmp_anexos (
  id bigserial primary key,
  pedido_id bigint not null references cmp_pedidos(id) on delete cascade,
  cotacao_id bigint references cmp_cotacoes(id) on delete cascade,
  tipo text not null check (tipo in ('foto', 'orcamento', 'nf', 'outro')),
  nome text not null,
  mime text not null,
  tamanho int not null,
  conteudo text not null,           -- base64 (fotos já reduzidas no aparelho); até ~6 MB
  por text,
  em timestamptz not null default now()
);
create index if not exists cmp_anexos_pedido on cmp_anexos (pedido_id);

create table if not exists cmp_eventos (
  id bigserial primary key,
  pedido_id bigint not null references cmp_pedidos(id) on delete cascade,
  acao text not null,
  de text, para text,
  comentario text,
  por text,
  em timestamptz not null default now()
);
create index if not exists cmp_eventos_pedido on cmp_eventos (pedido_id);

-- Histórico de preços das planilhas antigas (importado uma vez)
create table if not exists cmp_precos_hist (
  id bigserial primary key,
  predio_id text not null references gov_predios(id),
  data date,
  descricao text not null,
  unidade text,
  quantidade numeric(12,3),
  valor_unit numeric(14,2),
  fornecedor text,
  pagador text,
  finalidade text,
  arquivo text
);

alter table cmp_acessos enable row level security;
alter table cmp_pagadores enable row level security;
alter table cmp_finalidades enable row level security;
alter table cmp_fornecedores enable row level security;
alter table cmp_pedidos enable row level security;
alter table cmp_itens enable row level security;
alter table cmp_cotacoes enable row level security;
alter table cmp_precos enable row level security;
alter table cmp_anexos enable row level security;
alter table cmp_eventos enable row level security;
alter table cmp_precos_hist enable row level security;

-- ---------- Auxiliares ----------
create or replace function cmp__papel(u orc_usuarios) returns text
language sql stable security definer set search_path = public as $$
  select coalesce((select papel from cmp_acessos where usuario_id = u.id),
    case u.papel when 'lider' then 'solicitante' when 'admin' then 'compras' else 'leitura' end)
$$;

create or replace function cmp__usuario(p_pin text) returns orc_usuarios
language plpgsql stable security definer set search_path = public as $$
declare u orc_usuarios;
begin
  u := orc__usuario(p_pin);
  if cmp__papel(u) = 'sem' then raise exception 'Sem acesso ao app de compras' using errcode = 'P0001'; end if;
  return u;
end $$;

-- Pode ver o pedido? (prédio do usuário; solicitante vê só o próprio departamento)
create or replace function cmp__ve(u orc_usuarios, p cmp_pedidos) returns boolean
language sql stable security definer set search_path = public as $$
  select (u.predio_id is null or u.predio_id = p.predio_id)
     and (cmp__papel(u) <> 'solicitante' or u.departamento is null or p.departamento = u.departamento)
$$;

create or replace function cmp__pedido(u orc_usuarios, p_id bigint) returns cmp_pedidos
language plpgsql stable security definer set search_path = public as $$
declare p cmp_pedidos;
begin
  select * into p from cmp_pedidos where id = p_id;
  if p.id is null or not cmp__ve(u, p) then raise exception 'Pedido não encontrado' using errcode = 'P0001'; end if;
  return p;
end $$;

create or replace function cmp__evento(p_pedido bigint, p_acao text, p_de text, p_para text, p_com text, p_por text) returns void
language sql security definer set search_path = public as $$
  insert into cmp_eventos (pedido_id, acao, de, para, comentario, por) values (p_pedido, p_acao, p_de, p_para, nullif(trim(p_com), ''), p_por);
$$;

-- Total de uma cotação (itens x quantidade + frete)
create or replace function cmp__total_cotacao(p_cot bigint) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce((select sum(coalesce(pr.valor_unit, 0) * i.quantidade) from cmp_precos pr join cmp_itens i on i.id = pr.item_id where pr.cotacao_id = p_cot), 0)
       + coalesce((select frete from cmp_cotacoes where id = p_cot), 0)
$$;

-- ---------- RPCs ----------
create or replace function cmp_login(p_pin text) returns json
language plpgsql stable security definer set search_path = public as $$
declare u orc_usuarios;
begin
  perform pg_sleep(0.3);
  u := cmp__usuario(p_pin);
  return json_build_object('id', u.id, 'nome', u.nome, 'titulo', u.titulo, 'papel', cmp__papel(u), 'departamento', u.departamento, 'predio', u.predio_id,
    'predios', coalesce((select json_agg(json_build_object('id', id, 'nome', nome) order by ordem) from gov_predios
                         where ativo and (u.predio_id is null or id = u.predio_id)), '[]'::json));
end $$;

-- Tudo o que a tela inicial precisa: pedidos (sem anexos), pagadores, finalidades, fornecedores e catálogo de itens
create or replace function cmp_painel(p_pin text, p_predio text) returns json
language plpgsql stable security definer set search_path = public as $$
declare u orc_usuarios;
begin
  u := cmp__usuario(p_pin);
  perform orc__predio(u, p_predio);
  return json_build_object(
    'pedidos', coalesce((select json_agg(x order by x.atualizado_em desc) from (
      select p.id, p.numero, p.departamento, p.titulo, p.status, p.urgente, p.pagador_id, p.finalidade_id, p.finalidade, p.solicitante,
             p.solicitante_id, p.criado_em, p.atualizado_em, p.aprovado_em, p.total_aprovado, p.cotacao_id,
             (select count(*) from cmp_itens i where i.pedido_id = p.id)::int as n_itens,
             (select string_agg(i.descricao, ' · ' order by i.ordem, i.id) from cmp_itens i where i.pedido_id = p.id) as itens,
             (select count(*) from cmp_cotacoes c where c.pedido_id = p.id)::int as n_cot,
             (select min(cmp__total_cotacao(c.id)) from cmp_cotacoes c where c.pedido_id = p.id) as menor_cot,
             (select c.fornecedor from cmp_cotacoes c where c.id = p.cotacao_id) as fornecedor
      from cmp_pedidos p where p.predio_id = p_predio and cmp__ve(u, p)) x), '[]'::json),
    'pagadores', coalesce((select json_agg(g order by g.ordem) from cmp_pagadores g where g.predio_id = p_predio and g.ativo), '[]'::json),
    'finalidades', coalesce((select json_agg(f order by f.ordem, f.nome) from cmp_finalidades f
                             join cmp_pagadores g on g.id = f.pagador_id where g.predio_id = p_predio and f.ativo), '[]'::json),
    'fornecedores', coalesce((select json_agg(json_build_object('nome', nome, 'cnpj', cnpj, 'contato', contato) order by nome)
                              from cmp_fornecedores where predio_id = p_predio), '[]'::json),
    -- catálogo: último preço de cada item (pedidos aprovados no app + planilhas antigas)
    'catalogo', coalesce((select json_agg(c) from (
      select distinct on (orc__chave(t.descricao)) t.descricao, t.unidade, t.valor_unit, t.fornecedor, t.data
      from (
        select i.descricao, i.unidade, pr.valor_unit, c.fornecedor, p.aprovado_em::date as data
        from cmp_pedidos p join cmp_itens i on i.pedido_id = p.id
        join cmp_cotacoes c on c.id = p.cotacao_id join cmp_precos pr on pr.cotacao_id = c.id and pr.item_id = i.id
        where p.predio_id = p_predio and p.status in ('aprovado', 'comprado', 'recebido', 'pago')
        union all
        select h.descricao, h.unidade, h.valor_unit, h.fornecedor, h.data from cmp_precos_hist h where h.predio_id = p_predio
      ) t where orc__chave(t.descricao) <> ''
      order by orc__chave(t.descricao), t.data desc nulls last) c), '[]'::json));
end $$;

create or replace function cmp_pedido(p_pin text, p_id bigint) returns json
language plpgsql stable security definer set search_path = public as $$
declare u orc_usuarios; p cmp_pedidos;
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

-- Cria ou edita o pedido (cabeçalho + itens). Itens só mudam em rascunho/cotação.
create or replace function cmp_salvar_pedido(p_pin text, p_predio text, p_ped jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare u orc_usuarios; papel text; p cmp_pedidos; v_id bigint := (p_ped->>'id')::bigint; g cmp_pagadores; f cmp_finalidades;
        it jsonb; n int := 0; ids bigint[] := '{}'; iid bigint;
begin
  u := cmp__usuario(p_pin); papel := cmp__papel(u);
  perform orc__predio(u, p_predio);
  if papel = 'leitura' then raise exception 'Sem permissão' using errcode = 'P0001'; end if;
  if coalesce(trim(p_ped->>'titulo'), '') = '' then raise exception 'Dê um título ao pedido' using errcode = 'P0001'; end if;
  if v_id is null then
    insert into cmp_pedidos (predio_id, departamento, titulo, solicitante_id, solicitante)
    values (p_predio, coalesce(case when papel = 'solicitante' then u.departamento end, p_ped->>'departamento', 'manutencao'), p_ped->>'titulo', u.id, u.nome)
    returning id into v_id;
    perform cmp__evento(v_id, 'criado', null, 'rascunho', null, u.nome);
  else
    p := cmp__pedido(u, v_id);
    if p.predio_id <> p_predio then raise exception 'Pedido não encontrado' using errcode = 'P0001'; end if;
    if papel = 'solicitante' and (p.status <> 'rascunho' or p.solicitante_id <> u.id) then
      raise exception 'Este pedido já saiu do rascunho' using errcode = 'P0001'; end if;
    if p.status not in ('rascunho', 'cotacao', 'aprovacao', 'aprovado', 'comprado') then
      raise exception 'Pedido encerrado não pode ser editado' using errcode = 'P0001'; end if;
  end if;
  select * into p from cmp_pedidos where id = v_id;

  select * into g from cmp_pagadores where id = p_ped->>'pagador_id' and predio_id = p_predio;
  select * into f from cmp_finalidades where id = (p_ped->>'finalidade_id')::bigint and pagador_id = g.id;
  update cmp_pedidos set
    titulo = trim(p_ped->>'titulo'), urgente = coalesce((p_ped->>'urgente')::boolean, false), justificativa = nullif(trim(p_ped->>'justificativa'), ''),
    departamento = case when papel = 'solicitante' then departamento else coalesce(nullif(p_ped->>'departamento', ''), departamento) end,
    pagador_id = g.id, razao_social = g.razao_social, cnpj = g.cnpj, centro_custo = g.centro_custo,
    finalidade_id = f.id, finalidade = coalesce(f.nome, nullif(trim(p_ped->>'finalidade'), '')), projeto = coalesce(nullif(trim(p_ped->>'projeto'), ''), f.projeto),
    prazo_pagamento = case when papel = 'solicitante' then prazo_pagamento else nullif(trim(p_ped->>'prazo_pagamento'), '') end,
    forma_pagamento = case when papel = 'solicitante' then forma_pagamento else nullif(trim(p_ped->>'forma_pagamento'), '') end,
    prazo_entrega = case when papel = 'solicitante' then prazo_entrega else nullif(trim(p_ped->>'prazo_entrega'), '') end,
    frete = case when papel = 'solicitante' then frete else nullif(trim(p_ped->>'frete'), '') end,
    atualizado_em = now()
  where id = v_id;

  if p_ped ? 'itens' and p.status in ('rascunho', 'cotacao') then
    for it in select * from jsonb_array_elements(p_ped->'itens') loop
      continue when coalesce(trim(it->>'descricao'), '') = '';
      n := n + 1; iid := (it->>'id')::bigint;
      if iid is not null and exists (select 1 from cmp_itens where id = iid and pedido_id = v_id) then
        update cmp_itens set ordem = n, descricao = trim(it->>'descricao'), quantidade = coalesce((it->>'quantidade')::numeric, 1),
               unidade = coalesce(nullif(trim(it->>'unidade'), ''), 'unid') where id = iid;
      else
        insert into cmp_itens (pedido_id, ordem, descricao, quantidade, unidade)
        values (v_id, n, trim(it->>'descricao'), coalesce((it->>'quantidade')::numeric, 1), coalesce(nullif(trim(it->>'unidade'), ''), 'unid'))
        returning id into iid;
      end if;
      ids := ids || iid;
    end loop;
    delete from cmp_itens where pedido_id = v_id and not (id = any(ids));
  end if;
  return v_id;
end $$;

-- Cotação (compras/aprovador, com o pedido em cotação)
create or replace function cmp_salvar_cotacao(p_pin text, p_pedido bigint, p_cot jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare u orc_usuarios; p cmp_pedidos; v_id bigint := (p_cot->>'id')::bigint; k text; v jsonb; nome text := trim(p_cot->>'fornecedor');
begin
  u := cmp__usuario(p_pin);
  if cmp__papel(u) not in ('compras', 'aprovador') then raise exception 'Sem permissão' using errcode = 'P0001'; end if;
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
  insert into cmp_fornecedores (predio_id, nome, chave, cnpj, contato) values (p.predio_id, nome, orc__chave(nome), nullif(trim(p_cot->>'cnpj'), ''), nullif(trim(p_cot->>'contato'), ''))
  on conflict (predio_id, chave) do update set nome = excluded.nome, cnpj = coalesce(excluded.cnpj, cmp_fornecedores.cnpj),
    contato = coalesce(excluded.contato, cmp_fornecedores.contato), atualizado_em = now();
  update cmp_pedidos set atualizado_em = now() where id = p.id;
  return v_id;
end $$;

create or replace function cmp_excluir_cotacao(p_pin text, p_cot bigint) returns void
language plpgsql security definer set search_path = public as $$
declare u orc_usuarios; p cmp_pedidos;
begin
  u := cmp__usuario(p_pin);
  if cmp__papel(u) not in ('compras', 'aprovador') then raise exception 'Sem permissão' using errcode = 'P0001'; end if;
  p := cmp__pedido(u, (select pedido_id from cmp_cotacoes where id = p_cot));
  if p.status not in ('cotacao', 'aprovacao') then raise exception 'O pedido não está em cotação' using errcode = 'P0001'; end if;
  delete from cmp_cotacoes where id = p_cot;
end $$;

-- Mudança de etapa. p_dados: {cotacao_id} para aprovar; {nf, ok} para receber.
create or replace function cmp_acao(p_pin text, p_pedido bigint, p_acao text, p_comentario text default null, p_dados jsonb default '{}') returns text
language plpgsql security definer set search_path = public as $$
declare u orc_usuarios; papel text; p cmp_pedidos; novo text; cot bigint; dono boolean;
begin
  u := cmp__usuario(p_pin); papel := cmp__papel(u);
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

-- Anexos (foto do problema, orçamento em PDF, nota fiscal)
create or replace function cmp_anexar(p_pin text, p_pedido bigint, p_anexo jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare u orc_usuarios; p cmp_pedidos; v_id bigint; c text := p_anexo->>'conteudo';
begin
  u := cmp__usuario(p_pin);
  if cmp__papel(u) = 'leitura' then raise exception 'Sem permissão' using errcode = 'P0001'; end if;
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
declare u orc_usuarios; a cmp_anexos;
begin
  u := cmp__usuario(p_pin);
  select * into a from cmp_anexos where id = p_id;
  if a.id is null then raise exception 'Anexo não encontrado' using errcode = 'P0001'; end if;
  perform cmp__pedido(u, a.pedido_id);
  return json_build_object('nome', a.nome, 'mime', a.mime, 'conteudo', a.conteudo);
end $$;

create or replace function cmp_excluir_anexo(p_pin text, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare u orc_usuarios; a cmp_anexos;
begin
  u := cmp__usuario(p_pin);
  select * into a from cmp_anexos where id = p_id;
  if a.id is null then return; end if;
  perform cmp__pedido(u, a.pedido_id);
  if cmp__papel(u) not in ('compras', 'aprovador') and a.por is distinct from u.nome then
    raise exception 'Só quem anexou pode excluir' using errcode = 'P0001'; end if;
  delete from cmp_anexos where id = p_id;
end $$;

-- Só as RPCs públicas ficam expostas
revoke all on function cmp__papel(orc_usuarios), cmp__usuario(text), cmp__ve(orc_usuarios, cmp_pedidos), cmp__pedido(orc_usuarios, bigint),
  cmp__evento(bigint, text, text, text, text, text), cmp__total_cotacao(bigint) from public, anon, authenticated;

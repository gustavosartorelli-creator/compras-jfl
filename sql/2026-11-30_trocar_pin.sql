-- Qualquer usuário troca o próprio PIN (tocando no nome no topo do app). Aplicado em 30/11/2026.
-- "Escolha outro PIN" (sem dizer que já existe) para não revelar PINs de outras pessoas.
create or replace function cmp_trocar_pin(p_pin text, p_novo text) returns void
language plpgsql security definer set search_path = public as $$
declare u cmp_usuarios;
begin
  perform pg_sleep(0.3);
  u := cmp__usuario(p_pin);
  if coalesce(p_novo, '') !~ '^\d{4}$' then raise exception 'O PIN deve ter 4 números' using errcode = 'P0001'; end if;
  if p_novo = p_pin then raise exception 'O novo PIN é igual ao atual' using errcode = 'P0001'; end if;
  if exists (select 1 from cmp_usuarios where pin = p_novo) then raise exception 'Escolha outro PIN' using errcode = 'P0001'; end if;
  update cmp_usuarios set pin = p_novo where id = u.id;
end $$;

-- Valor unitário estimado por item, digitado por quem pede (o app sugere o último preço, mas pode ser trocado à mão,
-- porque os preços mudam). cmp_salvar_pedido grava valor_estimado; cmp_painel devolve "estimado" (soma qtd x valor) por pedido.
-- Aplicado em 27/11/2026 como migração "compras_valor_estimado" (as funções completas foram recriadas com estes campos).
alter table cmp_itens add column if not exists valor_estimado numeric(14,2);

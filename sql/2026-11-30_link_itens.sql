-- Link do produto em cada item (ex.: Mercado Livre). Aplicado em 30/11/2026.
-- cmp_salvar_pedido passou a gravar it->>'link' (insert) e a mantê-lo no update quando o app não manda a chave.
-- Texto que não começa com http aparece como observação (ex.: "Coral fosca").
alter table cmp_itens add column if not exists link text;
-- Na função cmp_salvar_pedido (versão de 2026-11-27_separar_orcamento.sql):
--   update: ..., valor_estimado = (it->>'valor_estimado')::numeric, link = case when it ? 'link' then nullif(trim(it->>'link'), '') else link end
--   insert: (pedido_id, ordem, descricao, quantidade, unidade, valor_estimado, link) values (..., nullif(trim(it->>'link'), ''))

-- Carga (30/11/2026): planilha "LISTA DE COMPRAS DEZEMBRO CONDOMINIO.xlsb" (OneDrive da manutenção), em nome do Willian, já enviados para cotação:
--   PC 0001 Condomínio (aba CONDOMINIO, 19 itens, estimado R$ 6.775, finalidade ELÉTRICA/HIDRÁULICA/PINTURA RESIDENCIAL)
--   PC 0002 SPE (aba SPE, 12 itens, estimado R$ 8.347, finalidade MANUTENÇÃO (OPEX))

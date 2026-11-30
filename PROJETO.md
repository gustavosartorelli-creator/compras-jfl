# Compras JFL: notas do projeto

## O que é
PWA de **pedidos de compra de manutenção** (começou pelo JML 747). Substitui as planilhas "Requisição de Compras ... .xlsx",
uma por pedido, espalhadas pelo SharePoint, e o modelo de orçamento com 3 fornecedores.
É um app **independente**: tem usuários, PINs e finalidades próprios. Do resto do ecossistema só usa a lista de prédios (`gov_predios`).

## Fluxo
1. **Rascunho**: o líder (ou a Sara) descreve o pedido: título, quem paga (Condomínio ou SPE), finalidade, itens, urgência,
   justificativa e fotos. Cada item tem **valor unitário estimado** (`cmp_itens.valor_estimado`): o app sugere o último preço
   (em cinza itálico), mas pode ser digitado à mão porque os preços mudam; digitado, a sugestão não sobrescreve mais.
   Sem cotação, o estimado é o valor que aparece no quadro (com "~"), no detalhe e no PDF.
2. **Em cotação**: a Sara lança as cotações (meta: 3) lado a lado, com frete, prazo, forma de pagamento e o PDF do fornecedor.
   O menor preço por item e no total fica em verde.
3. **Aguardando aprovação**: só o **Gustavo** aprova. Escolhe a cotação e vê quanto já foi aprovado naquela finalidade no mês e no ano.
   Pode devolver ou recusar (motivo obrigatório).
4. **Aprovado** → a Sara confirma a compra e as condições (prazo/forma de pagamento, entrega, frete) → **Comprado**.
5. **Recebido**: quem recebe confere com o pedido, informa a NF e anexa a foto; se houver diferença, descreve.
6. **Pago**: a Sara marca como pago.
Em qualquer etapa: comentários, anexos, **PDF** no mesmo layout da planilha antiga (com o comparativo de cotações) e
botão **WhatsApp** que monta a mensagem com o link direto do pedido (`#p=<id>`).

## Acessos
Tabela própria `cmp_usuarios` (PIN de 4 dígitos). Papéis: **aprovador** (Gustavo), **compras** (Sara: cota, compra e paga),
**solicitante** (vê só o próprio departamento; pede e confirma recebimento) e **leitura**.
Aba **Cadastros**: finalidades (compras e aprovador) e **Equipe e PINs** (só o aprovador vê e edita; ninguém tira o próprio acesso de aprovador).
Carga inicial (27/11/2026): Gustavo, Sara, Willian e Graciele. PINs sorteados no banco; veja e troque em Cadastros. Nunca coloque PINs nos arquivos.

## Onde está cada coisa
- **App:** `index.html` (HTML, CSS e JS num arquivo só, sem service worker).
- **Site:** https://gustavosartorelli-creator.github.io/compras-jfl/ (GitHub Pages, branch `main`, pasta raiz; repositório público,
  exigência do Pages gratuito; os dados ficam protegidos pelo PIN nas RPCs). Publica sozinho a cada commit na `main`.
- **Como publicar:** sem Git neste PC; pelo GitHub no Chrome (*Add file → Upload files → Commit directly to main*; para subpastas,
  `.../upload/main/sql`). Não envie `.claude/` nem `dados/` (histórico de preços, dados internos).
- **Banco:** Supabase `zzppioqshjiltllfpttg`, tabelas `cmp_`. SQL em `sql/` (uma por data; a de "separar_orcamento" é a versão atual das RPCs).
- **RPCs:** cmp_login, cmp_painel, cmp_pedido, cmp_salvar_pedido, cmp_salvar_cotacao, cmp_excluir_cotacao, cmp_acao,
  cmp_anexar, cmp_anexo, cmp_excluir_anexo, cmp_finalidades_listar, cmp_salvar_finalidade, cmp_usuarios_listar, cmp_salvar_usuario.
  Todas `SECURITY DEFINER` e validam o PIN; quem pode fazer o quê está em `cmp_acao` (o app só esconde botões, quem barra é o banco).
- **Anexos:** no próprio banco em base64 (`cmp_anexos`); fotos reduzidas no aparelho (1600 px). Limite 6 MB.
- **Quem paga:** `cmp_pagadores` (Condomínio = LUMINUS JARDINS, CC 2794; SPE = SPE JFL JML747 EMPREENDIMENTO, CC OPR00291). Sem tela; muda por SQL.
- **Histórico de preços:** `cmp_precos_hist` (planilhas antigas) + itens de pedidos aprovados no app (vale o mais recente).
  Carga de 27/11/2026: requisições de 2026 da pasta 3.JML747 no SharePoint (todos os departamentos), 1 linha por item, 174 itens.
  Extração completa em `dados/historico-2026.json` (só local). Cuidados: 19 arquivos "- Copia" ignorados; 25 sem data; nas planilhas
  de cortinas (Ivan) e Matoso o "Valor Unit" às vezes é o total da linha; há contas mensais (água, energia, café da manhã) misturadas.
- **Testar localmente:** servidor `compras-local` (porta 8793) no `.claude/launch.json` da pasta governanca-jfl.

## Pendências
- Outros prédios (cadastrar quem paga e finalidades).
- Notificação automática (hoje é pelo botão WhatsApp).

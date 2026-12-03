# Bilhetinho

Pedidos de música digitais para festas, bares e shows. A plateia pede pelo celular (com dedicatória e Pix opcional) e a banda vê tudo legível no tablet do palco.

**Versão de teste.** O Pix é simulado: nenhum pagamento de verdade acontece.

## Telas

| Endereço | Quem usa | O que faz |
| --- | --- | --- |
| `/e/<evento>` | Plateia (pelo QR code) | Pedir música, votar na fila, acompanhar os próprios pedidos |
| `/palco` | Tablet do palco | Fila ao vivo, "Vou tocar / Não tenho / Tocada", regra do Pix |
| `/banda` | Banda ou organizador | Login por e-mail, criar evento, QR da plateia, conectar o tablet |
| `/` | Todos | Página inicial |

## Coração (fase 2)

Na aba do coração, quem está na festa pode conhecer outras pessoas: declaração de 18+, conferência de localização (o tablet do palco registra o local da festa), selfie, "sou" e "quero conhecer", curtir ou passar, match e mensagens prontas (convite para drink, encontro no bar, dançar). Até 5 convites de drink por noite. Denunciar e bloquear; duas denúncias tiram o perfil, e o palco pode remover alguém. O banco está em `supabase/002_coracao.sql`.

## Como está montado

- Site estático (HTML, CSS e JavaScript, sem etapa de build), publicado na Vercel.
- Banco de dados, login e tempo real no Supabase. O esquema completo está em `supabase/schema.sql`.
- A plateia e o tablet entram com login anônimo do Supabase. A banda entra com link mágico por e-mail.
- Ninguém escreve direto nas tabelas: toda escrita passa por funções do banco que conferem as regras (música repetida vira voto, limite do fura-fila, só a banda ou o tablet pareado mexem no palco).
- Bibliotecas em `assets/vendor`: supabase-js 2.45.4 e qrcode-generator 1.4.4.

## Configuração

1. No Supabase, rode no SQL Editor, nesta ordem: `supabase/schema.sql`, `supabase/002_coracao.sql`, `supabase/003_mensagens.sql`, `supabase/004_local_preciso.sql`, `supabase/005_repertorio.sql`, `supabase/006_pix_real.sql`, `supabase/007_admin.sql` (área /admin) , `supabase/008_devolucao.sql` , `supabase/009_admin_devolvido.sql` , `supabase/010_janela_pedidos.sql` e `supabase/011_admin_excluir_banda.sql` (com a função `admin-delete-band`, JWT ligado) , `supabase/012_janela_2h.sql`, `supabase/013_codigo_palco.sql` e `supabase/014_estatisticas.sql`, mais a função `supabase/functions/pix-refund` (JWT desligado). Depois publique as funções `supabase/functions/pix` e `supabase/functions/pix-webhook` (esta com "Enforce JWT verification" desligado) e cadastre o segredo `MP_ACCESS_TOKEN`.
2. Em Authentication > Sign In / Providers, ligue **Allow anonymous sign-ins**.
3. Em Authentication > URL Configuration, coloque o endereço do site em **Site URL** e acrescente `https://<seu-site>/banda` em **Redirect URLs**.
4. Preencha `config.js` com a Project URL e a chave `anon public` (Project Settings > API).

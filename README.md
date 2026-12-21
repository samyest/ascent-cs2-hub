# Ascent · Sala Tática (CS2)

Painel do time: agenda com presença, kanban de treinos, posições por mapa, playbook de táticas, veto, anti-strats, histórico de partidas e vídeos de estudo.

Stack: React + Vite (frontend) e Supabase (banco de dados gratuito para os dados compartilhados do time). O login/sessão de cada dispositivo fica no localStorage.

---

## Configurar o banco

1. No Supabase, abra o **SQL Editor**, cole o arquivo `supabase.sql` inteiro e rode. Ele cria as tabelas e as funções e fecha a tabela de dados. Pode ser rodado de novo sem perder nada.
2. Ainda no SQL Editor, numa consulta separada, defina o nick do admin e as duas senhas (mínimo de 8 caracteres):

   ```sql
   select hub_definir_senhas('nick-do-admin', 'senha-do-admin', 'senha-do-time');
   ```

   Não salve essa linha preenchida em nenhum arquivo. Para trocar as senhas depois, rode de novo com as novas: todo mundo é desconectado e entra com a senha nova.
3. Crie o arquivo `.env` a partir do `.env.example`, com a URL e a chave anon do projeto, e rode `npm install` e `npm run dev`.

## Como o login funciona

As senhas não ficam no código. O banco guarda só o hash delas, e quem confere nick e senha é a função `hub_login`, que devolve um token de sessão válido por 30 dias. A tabela `storage` não aceita leitura nem escrita direta: o app só lê e grava pelas funções `hub_ler` e `hub_gravar`, que exigem esse token. Depois de 10 senhas erradas para o mesmo nick (ou 50 no total) em 15 minutos, o login fica bloqueado por 15 minutos.

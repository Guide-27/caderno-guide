-- ═══════════════════════════════════════════════════════════════════════
-- MIGRAÇÃO — Comunidade Guide ("Guiders")  ·  módulo social do Hub do Cliente
-- Rode no SQL Editor do projeto Supabase (fkbvwcppbjlodtnjrmbw).
-- Idempotente: pode rodar mais de uma vez sem quebrar nada existente.
--
-- Depende de: projetos, arquitetos, briefing_respostas (já existentes).
-- NÃO substitui supabase-migration-hub-cliente.sql — é complementar.
-- ═══════════════════════════════════════════════════════════════════════

-- ─────────────────────────────────────────────────────────────────────────
-- 0. Schema privado + helpers de identidade (SECURITY DEFINER)
-- ─────────────────────────────────────────────────────────────────────────
-- Não há role no JWT: "quem é Guider / Guide / arquiteto" é resolvido por
-- lookup de e-mail. Encapsulamos em funções SECURITY DEFINER (rodam como dono,
-- ignoram RLS das tabelas que consultam) num schema não exposto na API.
-- Cada função é estável e chamada UMA vez por query quando usada como
-- `(select private.fn())` nas policies (padrão de performance de RLS).

create schema if not exists private;

-- Equipe que opera o perfil institucional da Guide (curadoria/moderação).
-- Semear manualmente pelo Table Editor com o(s) e-mail(s) da conta Guide.
create table if not exists private.comunidade_equipe (
  email text primary key,
  criado_em timestamptz not null default now()
);
-- Sem policy e sem GRANT: só o service_role e as funções SECURITY DEFINER
-- abaixo enxergam esta tabela. Ninguém a lê via API do cliente.

create or replace function private.is_arquiteto()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.arquitetos a where a.email = (select auth.email())
  );
$$;

create or replace function private.is_guider()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.projetos p where p.email = (select auth.email())
  );
$$;

create or replace function private.is_guide_team()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from private.comunidade_equipe e where e.email = (select auth.email())
  );
$$;

-- Porta de entrada da comunidade: é Guider OU equipe Guide, e NUNCA arquiteto
-- (cinto-e-suspensório: se alguém for cliente E arquiteto, o arquiteto vence e
-- é barrado, protegendo o dado social do cliente do concorrente).
create or replace function private.pode_ver_comunidade()
returns boolean language sql stable security definer set search_path = '' as $$
  select (private.is_guider() or private.is_guide_team())
     and not private.is_arquiteto();
$$;

-- projeto_id do Guider atual (para snapshot de empreendimento/autoria).
create or replace function private.meu_projeto_id()
returns uuid language sql stable security definer set search_path = '' as $$
  select p.id from public.projetos p
  where p.email = (select auth.email())
  order by p.id limit 1;
$$;

revoke execute on function private.is_arquiteto(), private.is_guider(),
  private.is_guide_team(), private.pode_ver_comunidade(), private.meu_projeto_id()
  from public, anon;
grant execute on function private.is_arquiteto(), private.is_guider(),
  private.is_guide_team(), private.pode_ver_comunidade(), private.meu_projeto_id()
  to authenticated;

-- IMPORTANTE: as policies chamam essas funções com a permissão de quem está logado.
-- Sem o USAGE no schema, toda consulta da Comunidade falharia com
-- "permission denied for schema private". A tabela comunidade_equipe continua
-- fechada (sem GRANT): só as funções acima, que rodam como dono, a enxergam.
grant usage on schema private to authenticated;

-- ─────────────────────────────────────────────────────────────────────────
-- 1. comunidade_perfis — perfil do Guider e perfil institucional da Guide
-- ─────────────────────────────────────────────────────────────────────────
-- fase e empreendimento NÃO são gravados aqui: a fase ATUAL do Guider é
-- derivada de projetos.etapa_atual/marcos no client (evita drift). O que o
-- post carrega é um SNAPSHOT da fase no momento da publicação (ver posts).
create table if not exists comunidade_perfis (
  user_id uuid primary key references auth.users(id) on delete cascade,
  projeto_id uuid references projetos(id) on delete set null,
  tipo text not null default 'guider' check (tipo in ('guider','guide')),
  nome text,
  foto_url text,
  bio text,
  estilo jsonb not null default '{}'::jsonb,   -- gostos puxados do briefing (opt-in)
  selo_verificado boolean not null default true,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);
create index if not exists comunidade_perfis_projeto_idx on comunidade_perfis (projeto_id);

alter table comunidade_perfis enable row level security;

drop policy if exists "comunidade le perfis" on comunidade_perfis;
create policy "comunidade le perfis" on comunidade_perfis for select to authenticated
  using ((select private.pode_ver_comunidade()));

-- Cada pessoa mexe só no PRÓPRIO perfil, e NUNCA pode se promover a "guide":
-- o selo/crachá da Guide vem de perfil.tipo, então só a equipe (private.comunidade_equipe)
-- pode ter tipo='guide'. Também impede apontar o perfil para o projeto de outra pessoa.
drop policy if exists "guider gerencia proprio perfil" on comunidade_perfis;
drop policy if exists "membro cria proprio perfil" on comunidade_perfis;
create policy "membro cria proprio perfil" on comunidade_perfis for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and (select private.pode_ver_comunidade())
    and (
      (tipo = 'guider' and (projeto_id is null or projeto_id = (select private.meu_projeto_id())))
      or (tipo = 'guide' and (select private.is_guide_team()))
    )
  );

drop policy if exists "membro edita proprio perfil" on comunidade_perfis;
create policy "membro edita proprio perfil" on comunidade_perfis for update to authenticated
  using (user_id = (select auth.uid()))
  with check (
    user_id = (select auth.uid())
    and (select private.pode_ver_comunidade())
    and (
      (tipo = 'guider' and (projeto_id is null or projeto_id = (select private.meu_projeto_id())))
      or (tipo = 'guide' and (select private.is_guide_team()))
    )
  );

-- ─────────────────────────────────────────────────────────────────────────
-- 2. comunidade_fornecedores — entidade dedup'ada (marketplace-ready)
-- ─────────────────────────────────────────────────────────────────────────
-- A entidade fornecedor é separada do post: vários posts podem recomendar o
-- mesmo fornecedor. `nome_norm` (minúsculo/trim) alimenta busca e dedupe leve.
create table if not exists comunidade_fornecedores (
  id uuid primary key default gen_random_uuid(),
  nome text not null,
  nome_norm text generated always as (lower(btrim(nome))) stored,
  categoria text not null,
  contato text,
  regiao text,
  criado_por uuid references auth.users(id) on delete set null,
  criado_em timestamptz not null default now()
);
create index if not exists comunidade_fornecedores_nome_norm_idx on comunidade_fornecedores (nome_norm);
create index if not exists comunidade_fornecedores_categoria_idx on comunidade_fornecedores (categoria);
create index if not exists comunidade_fornecedores_criado_por_idx on comunidade_fornecedores (criado_por);

alter table comunidade_fornecedores enable row level security;

drop policy if exists "comunidade le fornecedores" on comunidade_fornecedores;
create policy "comunidade le fornecedores" on comunidade_fornecedores for select to authenticated
  using ((select private.pode_ver_comunidade()));

drop policy if exists "guider cria fornecedor" on comunidade_fornecedores;
create policy "guider cria fornecedor" on comunidade_fornecedores for insert to authenticated
  with check ((select private.pode_ver_comunidade()) and criado_por = (select auth.uid()));

drop policy if exists "criador ou guide edita fornecedor" on comunidade_fornecedores;
create policy "criador ou guide edita fornecedor" on comunidade_fornecedores for update to authenticated
  using (criado_por = (select auth.uid()) or (select private.is_guide_team()))
  with check (criado_por = (select auth.uid()) or (select private.is_guide_team()));

-- ─────────────────────────────────────────────────────────────────────────
-- 3. comunidade_produtos — entidade loja/produto (embrião do afiliado)
-- ─────────────────────────────────────────────────────────────────────────
create table if not exists comunidade_produtos (
  id uuid primary key default gen_random_uuid(),
  nome text not null,
  loja text check (loja in ('shopee','mercado_livre','loja_fisica','outra')),
  categoria text,
  link text,
  foto_url text,
  criado_por uuid references auth.users(id) on delete set null,
  criado_em timestamptz not null default now()
);
create index if not exists comunidade_produtos_categoria_idx on comunidade_produtos (categoria);
create index if not exists comunidade_produtos_criado_por_idx on comunidade_produtos (criado_por);

alter table comunidade_produtos enable row level security;

drop policy if exists "comunidade le produtos" on comunidade_produtos;
create policy "comunidade le produtos" on comunidade_produtos for select to authenticated
  using ((select private.pode_ver_comunidade()));

drop policy if exists "guider cria produto" on comunidade_produtos;
create policy "guider cria produto" on comunidade_produtos for insert to authenticated
  with check ((select private.pode_ver_comunidade()) and criado_por = (select auth.uid()));

drop policy if exists "criador ou guide edita produto" on comunidade_produtos;
create policy "criador ou guide edita produto" on comunidade_produtos for update to authenticated
  using (criado_por = (select auth.uid()) or (select private.is_guide_team()))
  with check (criado_por = (select auth.uid()) or (select private.is_guide_team()));

-- ─────────────────────────────────────────────────────────────────────────
-- 4. comunidade_posts — feed único (evolui a tabela mínima já existente)
-- ─────────────────────────────────────────────────────────────────────────
-- A tabela já existe (versão mínima do Hub). Evoluímos com ADD COLUMN + troca
-- de policies; NÃO recriamos. Colunas antigas (autor_nome, texto, foto_*) ficam
-- como legado nullable — o novo render usa `conteudo` (JSONB por tipo).
create table if not exists comunidade_posts (
  id uuid primary key default gen_random_uuid(),
  criado_em timestamptz not null default now()
);

alter table comunidade_posts add column if not exists autor_user_id uuid default auth.uid();
alter table comunidade_posts add column if not exists autor_tipo text default 'guider';
alter table comunidade_posts add column if not exists tipo text;
alter table comunidade_posts add column if not exists fase text;          -- snapshot da fase no momento do post
alter table comunidade_posts add column if not exists empreendimento text; -- snapshot (etiqueta/filtro; null = todos)
alter table comunidade_posts add column if not exists conteudo jsonb not null default '{}'::jsonb;
alter table comunidade_posts add column if not exists status text not null default 'publicado';
alter table comunidade_posts add column if not exists fornecedor_id uuid references comunidade_fornecedores(id) on delete set null;
alter table comunidade_posts add column if not exists produto_id uuid references comunidade_produtos(id) on delete set null;
alter table comunidade_posts add column if not exists resolvido boolean not null default false; -- template "Pergunte à comunidade"
-- projeto_id existia como NOT NULL; posts da Guide (marca) não têm projeto.
alter table comunidade_posts alter column projeto_id drop not null;

-- FK de autor → perfil (permite join do feed sem N+1; nome/foto vêm do perfil).
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'comunidade_posts_autor_perfil_fkey') then
    alter table comunidade_posts
      add constraint comunidade_posts_autor_perfil_fkey
      foreign key (autor_user_id) references comunidade_perfis(user_id) on delete cascade;
  end if;
end $$;

-- Enums via CHECK (idempotentes). Trocar o corpo do CHECK é a única alteração
-- necessária para adicionar um template novo no futuro; `conteudo` não muda.
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'comunidade_posts_tipo_chk') then
    alter table comunidade_posts add constraint comunidade_posts_tipo_chk check (tipo in (
      'dica','ideia_criativa','pergunta','experiencia_guide','fornecedor','produto','moodboard'
    ));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'comunidade_posts_autor_tipo_chk') then
    alter table comunidade_posts add constraint comunidade_posts_autor_tipo_chk check (autor_tipo in ('guider','guide'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'comunidade_posts_fase_chk') then
    alter table comunidade_posts add constraint comunidade_posts_fase_chk check (fase is null or fase in (
      'chaves','vistoria','agi','obra','morando'
    ));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'comunidade_posts_status_chk') then
    alter table comunidade_posts add constraint comunidade_posts_status_chk check (status in ('publicado','rascunho','oculto'));
  end if;
end $$;

-- Índices do feed. Paginação keyset por (criado_em desc, id desc); só posts
-- publicados são varridos (índice parcial menor/rápido). Filtros por chip de
-- fase e por empreendimento ganham índices parciais próprios.
create index if not exists comunidade_posts_feed_idx
  on comunidade_posts (criado_em desc, id desc) where status = 'publicado';
create index if not exists comunidade_posts_fase_idx
  on comunidade_posts (fase, criado_em desc) where status = 'publicado';
create index if not exists comunidade_posts_empreend_idx
  on comunidade_posts (empreendimento, criado_em desc) where status = 'publicado';
create index if not exists comunidade_posts_autor_idx on comunidade_posts (autor_user_id);
create index if not exists comunidade_posts_fornecedor_idx on comunidade_posts (fornecedor_id);
create index if not exists comunidade_posts_produto_idx on comunidade_posts (produto_id);

alter table comunidade_posts enable row level security;

-- Substitui as policies antigas (leitura restrita ao mesmo empreendimento).
drop policy if exists "cliente le posts do proprio empreendimento" on comunidade_posts;
drop policy if exists "cliente publica seus posts" on comunidade_posts;

-- SELECT: qualquer membro da comunidade vê o que está PUBLICADO; o autor vê
-- também os próprios rascunhos/ocultos. Filtro de status na RLS, não só no client.
drop policy if exists "comunidade le posts publicados" on comunidade_posts;
create policy "comunidade le posts publicados" on comunidade_posts for select to authenticated
  using (
    (select private.pode_ver_comunidade())
    and (status = 'publicado' or autor_user_id = (select auth.uid()))
  );

-- INSERT: autor = usuário atual; Guider só posta como 'guider', equipe Guide só como 'guide'.
drop policy if exists "membro publica seus posts" on comunidade_posts;
create policy "membro publica seus posts" on comunidade_posts for insert to authenticated
  with check (
    autor_user_id = (select auth.uid())
    and status in ('publicado','rascunho')
    and (
      (autor_tipo = 'guider' and (select private.is_guider()) and not (select private.is_arquiteto())
        and (projeto_id is null or projeto_id = (select private.meu_projeto_id())))
      or (autor_tipo = 'guide' and (select private.is_guide_team()))
    )
  );

-- UPDATE: o autor edita o próprio post (ex.: marcar pergunta como resolvida), mas
--   · não pode se passar pela Guide (autor_tipo fica 'guider');
--   · não pode "desocultar" um post que a Guide escondeu (status 'oculto' é só da equipe).
-- A equipe Guide modera qualquer post (ocultar/reexibir).
drop policy if exists "autor ou guide edita post" on comunidade_posts;
create policy "autor ou guide edita post" on comunidade_posts for update to authenticated
  using (
    (autor_user_id = (select auth.uid()) and status <> 'oculto')
    or (select private.is_guide_team())
  )
  with check (
    (autor_user_id = (select auth.uid()) and autor_tipo = 'guider' and status in ('publicado','rascunho'))
    or (select private.is_guide_team())
  );

drop policy if exists "autor ou guide remove post" on comunidade_posts;
create policy "autor ou guide remove post" on comunidade_posts for delete to authenticated
  using (autor_user_id = (select auth.uid()) or (select private.is_guide_team()));

-- ─────────────────────────────────────────────────────────────────────────
-- 5. comunidade_reacoes — reações personalizadas (não "like" genérico)
-- ─────────────────────────────────────────────────────────────────────────
create table if not exists comunidade_reacoes (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references comunidade_posts(id) on delete cascade,
  user_id uuid not null default auth.uid(),
  tipo_reacao text not null check (tipo_reacao in ('ajudou','salvei','forca','inspirou')),
  criado_em timestamptz not null default now(),
  unique (post_id, user_id, tipo_reacao)   -- 1 reação de cada tipo por pessoa/post
);
create index if not exists comunidade_reacoes_post_idx on comunidade_reacoes (post_id);
create index if not exists comunidade_reacoes_user_idx on comunidade_reacoes (user_id);

alter table comunidade_reacoes enable row level security;

drop policy if exists "comunidade le reacoes" on comunidade_reacoes;
create policy "comunidade le reacoes" on comunidade_reacoes for select to authenticated
  using ((select private.pode_ver_comunidade()));

-- Só reage a post que a pessoa consegue ver (a RLS de comunidade_posts vale dentro do exists).
drop policy if exists "membro reage" on comunidade_reacoes;
create policy "membro reage" on comunidade_reacoes for insert to authenticated
  with check (
    (select private.pode_ver_comunidade())
    and user_id = (select auth.uid())
    and exists (select 1 from comunidade_posts p where p.id = post_id)
  );

drop policy if exists "membro retira reacao" on comunidade_reacoes;
create policy "membro retira reacao" on comunidade_reacoes for delete to authenticated
  using (user_id = (select auth.uid()));

-- ─────────────────────────────────────────────────────────────────────────
-- 6. comunidade_comentarios — comentários simples (base do "Pergunte")
-- ─────────────────────────────────────────────────────────────────────────
create table if not exists comunidade_comentarios (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references comunidade_posts(id) on delete cascade,
  autor_user_id uuid not null default auth.uid(),
  texto text not null,
  criado_em timestamptz not null default now()
);
create index if not exists comunidade_comentarios_post_idx on comunidade_comentarios (post_id, criado_em);
create index if not exists comunidade_comentarios_autor_idx on comunidade_comentarios (autor_user_id);

-- O app busca nome/foto de quem comentou direto na mesma consulta (join com o perfil).
-- Isso só funciona se existir uma ligação (chave estrangeira) comentário → perfil;
-- sem ela, listar e enviar comentários falhava sempre.
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'comunidade_comentarios_autor_perfil_fkey') then
    alter table comunidade_comentarios
      add constraint comunidade_comentarios_autor_perfil_fkey
      foreign key (autor_user_id) references comunidade_perfis(user_id) on delete cascade;
  end if;
  if not exists (select 1 from pg_constraint where conname = 'comunidade_comentarios_texto_chk') then
    alter table comunidade_comentarios
      add constraint comunidade_comentarios_texto_chk check (char_length(btrim(texto)) between 1 and 500);
  end if;
end $$;

alter table comunidade_comentarios enable row level security;

drop policy if exists "comunidade le comentarios" on comunidade_comentarios;
create policy "comunidade le comentarios" on comunidade_comentarios for select to authenticated
  using ((select private.pode_ver_comunidade()));

-- Só comenta em post que a pessoa consegue ver (post oculto/rascunho alheio fica de fora).
drop policy if exists "membro comenta" on comunidade_comentarios;
create policy "membro comenta" on comunidade_comentarios for insert to authenticated
  with check (
    (select private.pode_ver_comunidade())
    and autor_user_id = (select auth.uid())
    and exists (select 1 from comunidade_posts p where p.id = post_id)
  );

drop policy if exists "autor ou guide edita comentario" on comunidade_comentarios;
create policy "autor ou guide edita comentario" on comunidade_comentarios for update to authenticated
  using (autor_user_id = (select auth.uid()))
  with check (autor_user_id = (select auth.uid()));

drop policy if exists "autor ou guide remove comentario" on comunidade_comentarios;
create policy "autor ou guide remove comentario" on comunidade_comentarios for delete to authenticated
  using (autor_user_id = (select auth.uid()) or (select private.is_guide_team()));

-- ─────────────────────────────────────────────────────────────────────────
-- 7. comunidade_fornecedor_alertas — SINAL PRIVADO negativo p/ a Guide
-- ─────────────────────────────────────────────────────────────────────────
-- Construído independentemente da decisão pendente sobre o modelo de avaliação
-- pública. Um Guider registra uma experiência ruim; NUNCA é público. A Guide
-- acumula inteligência de qualidade sem expor ninguém. O autor pode reler o que
-- enviou (UX/confiança); ninguém mais além da equipe Guide vê.
create table if not exists comunidade_fornecedor_alertas (
  id uuid primary key default gen_random_uuid(),
  fornecedor_id uuid references comunidade_fornecedores(id) on delete set null,
  fornecedor_nome text,                 -- fallback quando o fornecedor não está catalogado
  reportado_por uuid not null default auth.uid(),
  relato text not null,
  eixos jsonb not null default '{}'::jsonb,   -- {prazo, qualidade, preco, comunicacao} opcional
  empreendimento text,                  -- snapshot
  criado_em timestamptz not null default now()
);
create index if not exists comunidade_alertas_fornecedor_idx on comunidade_fornecedor_alertas (fornecedor_id);
create index if not exists comunidade_alertas_reportado_por_idx on comunidade_fornecedor_alertas (reportado_por);

alter table comunidade_fornecedor_alertas enable row level security;

drop policy if exists "guide le alertas; autor le os seus" on comunidade_fornecedor_alertas;
create policy "guide le alertas; autor le os seus" on comunidade_fornecedor_alertas for select to authenticated
  using ((select private.is_guide_team()) or reportado_por = (select auth.uid()));

drop policy if exists "guider registra alerta" on comunidade_fornecedor_alertas;
create policy "guider registra alerta" on comunidade_fornecedor_alertas for insert to authenticated
  with check ((select private.is_guider()) and not (select private.is_arquiteto()) and reportado_por = (select auth.uid()));

do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'comunidade_alertas_relato_chk') then
    alter table comunidade_fornecedor_alertas
      add constraint comunidade_alertas_relato_chk check (char_length(btrim(relato)) between 1 and 1000);
  end if;
end $$;

-- ═══════════════════════════════════════════════════════════════════════
-- FIM. Lembretes pós-migração (manual, fora deste script):
--   1. Semear private.comunidade_equipe com o(s) e-mail(s) da conta Guide, ex.:
--        insert into private.comunidade_equipe (email) values ('email-da-guide@...')
--        on conflict do nothing;
--   2. Criar o usuário Supabase da conta Guide e sua linha em comunidade_perfis
--      (tipo='guide', nome='Guide', foto institucional). Pelo SQL Editor (que roda
--      como dono) o insert passa mesmo sem estar logado como a Guide.
--   3. Fotos: o app envia para o bucket projetos-imagens em comunidade/<user_id>/...
--      (mesmo bucket do Mural e da Vistoria). Se o envio de foto falhar com
--      "row-level security", falta a regra de Storage abaixo — rode só se precisar:
--
--   create policy "comunidade envia fotos" on storage.objects for insert to authenticated
--     with check (
--       bucket_id = 'projetos-imagens'
--       and (storage.foldername(name))[1] = 'comunidade'
--       and (storage.foldername(name))[2] = (select auth.uid())::text
--     );
-- ═══════════════════════════════════════════════════════════════════════

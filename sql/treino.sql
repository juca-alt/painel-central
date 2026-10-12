-- ============================================================================
-- PAINEL CENTRAL · 🏋️ TREINO (módulo Jucá Saúde) — fichas, variações de casa e histórico
-- App: Painel Central (juca-alt/painel-central). Migration: treino (v1) · T1
-- Projeto Supabase: mieqsiojvfiqrhectquc (COMPARTILHADO com Pipe X + central-financeira)
-- REGRA DE OURO: só ADICIONA objetos com prefixo treino_. NÃO altera/dropa/referencia
--   nada de Pipe X nem do central-financeira.
-- Fonte da verdade das fichas: Notion "Treino — Ficha Mestre (academia + casa)"
--   https://app.notion.com/p/3f7681f952bc8160a82af9628207dfc1 (capturada em 12/10/2026).
-- Modelo (6 tabelas):
--   treino_exercicios      catálogo ÚNICO de exercícios (fonte única — treinos só referenciam)
--   treino_variacoes_casa  1 variação de casa por exercício (coach / herdado / sugestao)
--   treino_treinos         as fichas (longo/curto, duração, foco)
--   treino_itens           exercício × treino: ordem, séries, alvo, técnica
--   treino_sessoes         uma ida ao treino (academia/casa), finalizada ou não
--   treino_series          cada série registrada (kg/reps ou tempo; feito/pulado)
--   "Anterior" = última treino_series 'feito' do mesmo exercício, em qualquer treino (T3).
-- Isolamento: RLS owner-isolado (auth.uid()) em TODAS as tabelas. Grant só a
--   `authenticated`, NUNCA a `anon` (repo é público). ENUMs: text + CHECK.
-- Rodar: colar no SQL Editor do Supabase e Run. IDEMPOTENTE (rodar 2× = mesmo resultado):
--   DDL com if not exists / or replace / drop if exists; seed com on conflict do nothing.
-- Escrita no app: PostgREST direto (SB.rest), igual Adega/Gael/Contatos.
-- Vídeos: IDs transcritos de print foram conferidos no oEmbed do YouTube em 12/10/2026;
--   4 tinham I/l trocados (extensora, abdutora, puxada, remada) e já vão corrigidos.
-- ============================================================================

-- ----- UP -----

-- Função reutilizável de updated_at (idempotente; mesma do central-financeira / gael_ / painel_).
create or replace function set_updated_at()
returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end;
$$;

-- 1) Catálogo de exercícios
create table if not exists public.treino_exercicios (
  id           uuid primary key default gen_random_uuid(),
  owner        uuid not null default auth.uid(),
  nome         text not null,
  tipo_medida  text not null default 'reps' check (tipo_medida in ('reps','tempo')),
  alerta       text,                                    -- ex.: "Atenção tornozelo direito"
  created_at   timestamptz default now(),
  updated_at   timestamptz default now(),
  unique (owner, nome)
);

-- 2) Variação de casa (1 por exercício)
create table if not exists public.treino_variacoes_casa (
  id                uuid primary key default gen_random_uuid(),
  owner             uuid not null default auth.uid(),
  exercicio_id      uuid not null references public.treino_exercicios(id) on delete cascade,
  nome              text not null,
  series_reps_casa  text,                               -- ex.: "3×20" (null = mesmas séries da academia)
  video_url         text,                               -- YouTube Shorts; null se o embed falhar
  origem            text not null check (origem in ('coach','herdado','sugestao')),
  created_at        timestamptz default now(),
  updated_at        timestamptz default now(),
  unique (exercicio_id)
);

-- 3) Fichas
create table if not exists public.treino_treinos (
  id           uuid primary key default gen_random_uuid(),
  owner        uuid not null default auth.uid(),
  nome         text not null,
  duracao_min  smallint check (duracao_min is null or duracao_min > 0),
  duracao_max  smallint check (duracao_max is null or duracao_max >= duracao_min),
  familia      text not null check (familia in ('longo','curto')),
  foco         text,
  created_at   timestamptz default now(),
  updated_at   timestamptz default now(),
  unique (owner, nome)
);

-- 4) Itens da ficha (referenciam o catálogo — nunca duplicam texto)
create table if not exists public.treino_itens (
  id            uuid primary key default gen_random_uuid(),
  owner         uuid not null default auth.uid(),
  treino_id     uuid not null references public.treino_treinos(id) on delete cascade,
  ordem         smallint not null check (ordem > 0),
  exercicio_id  uuid not null references public.treino_exercicios(id),
  series        smallint not null check (series > 0),
  alvo          text not null,                          -- "12", "30s/lado", "60s"
  tecnica       text check (tecnica is null or tecnica in ('drop','ponto_zero','cluster','progressao')),
  obs           text,
  created_at    timestamptz default now(),
  updated_at    timestamptz default now(),
  unique (treino_id, ordem)
);

-- 5) Sessões (uma ida ao treino)
create table if not exists public.treino_sessoes (
  id          uuid primary key default gen_random_uuid(),
  owner       uuid not null default auth.uid(),
  treino_id   uuid not null references public.treino_treinos(id),
  data        date not null default current_date,
  modo        text not null check (modo in ('academia','casa')),
  finalizada  boolean not null default false,
  created_at  timestamptz default now(),
  updated_at  timestamptz default now()
);

-- 6) Séries registradas
create table if not exists public.treino_series (
  id              uuid primary key default gen_random_uuid(),
  owner           uuid not null default auth.uid(),
  sessao_id       uuid not null references public.treino_sessoes(id) on delete cascade,
  treino_item_id  uuid not null references public.treino_itens(id),
  n_serie         smallint not null check (n_serie > 0),
  carga_kg        numeric(6,2) check (carga_kg is null or carga_kg >= 0),
  reps            smallint check (reps is null or reps >= 0),
  tempo_s         smallint check (tempo_s is null or tempo_s >= 0),
  status          text not null check (status in ('feito','pulado')),
  created_at      timestamptz default now(),
  updated_at      timestamptz default now(),
  unique (sessao_id, treino_item_id, n_serie)
);

create index if not exists idx_treino_exercicios_owner on public.treino_exercicios(owner);
create index if not exists idx_treino_treinos_owner    on public.treino_treinos(owner);
create index if not exists idx_treino_itens_exercicio  on public.treino_itens(exercicio_id);
create index if not exists idx_treino_sessoes_owner    on public.treino_sessoes(owner, data desc);
create index if not exists idx_treino_series_item      on public.treino_series(treino_item_id);

-- updated_at + RLS + grants: mesmo bloco para as 6 tabelas
do $$
declare t text;
begin
  foreach t in array array['treino_exercicios','treino_variacoes_casa','treino_treinos',
                           'treino_itens','treino_sessoes','treino_series'] loop
    execute format('drop trigger if exists trg_%1$s_updated on public.%1$I', t);
    execute format('create trigger trg_%1$s_updated before update on public.%1$I
                      for each row execute function set_updated_at()', t);
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists %1$s_all on public.%1$I', t);
    execute format('create policy %1$s_all on public.%1$I
                      for all using (owner = auth.uid()) with check (owner = auth.uid())', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
  end loop;
end $$;

-- ----- SEED: fichas reais do Gustavo (5 treinos · 27 itens · 20 exercícios · 20 variações) -----
-- No SQL Editor auth.uid() é NULL, então o dono é resolvido pelo email do Gustavo.
-- Se o usuário ainda não existir em auth.users, o seed não insere nada (e não quebra);
-- rode de novo depois do 1º login.

-- 1) Exercícios
insert into public.treino_exercicios (owner, nome, tipo_medida, alerta)
select u.id, e.nome, e.tipo_medida, e.alerta
from (values
  ('Leg press horizontal',          'reps',  'Atenção tornozelo direito'),
  ('Leg press 45°',                 'reps',  'Atenção tornozelo direito'),
  ('Cadeira extensora',             'reps',  'Atenção tornozelo direito'),
  ('Cadeira flexora',               'reps',  null),
  ('Cadeira abdutora',              'reps',  null),
  ('Cadeira adutora',               'reps',  null),
  ('Panturrilha máquina',           'reps',  'Atenção tornozelo direito'),
  ('Prancha lateral mão no chão',   'tempo', null),
  ('Prancha',                       'tempo', null),
  ('Supino máquina',                'reps',  null),
  ('Supino na polia',               'reps',  null),
  ('Puxada frente pegada supinada', 'reps',  null),
  ('Puxada frente pegada aberta',   'reps',  null),
  ('Desenvolvimento máquina',       'reps',  null),
  ('Remada máquina',                'reps',  null),
  ('Tríceps na polia',              'reps',  null),
  ('Rosca direta no cabo',          'reps',  null),
  ('Abdominal reto com carga',      'reps',  null),
  ('Elevação lateral com halteres', 'reps',  null),
  ('Elevação pélvica máquina',      'reps',  null)
) as e(nome, tipo_medida, alerta)
join auth.users u on lower(u.email) = 'juca@segurocomjuca.com'
on conflict (owner, nome) do nothing;

-- 2) Variações de casa
insert into public.treino_variacoes_casa (owner, exercicio_id, nome, series_reps_casa, video_url, origem)
select x.owner, x.id, v.nome, v.series_reps_casa, v.video_url, v.origem
from (values
  ('Leg press horizontal',          'Agachamento simples',                                  '3×20', null,                                      'coach'),
  ('Leg press 45°',                 'Agachamento simples',                                  null,   null,                                      'herdado'),
  ('Cadeira extensora',             'Ananias',                                              null,   'https://youtube.com/shorts/IIkjmfViT8M', 'coach'),
  ('Cadeira flexora',               'Stiff com elástico',                                   null,   'https://youtube.com/shorts/0YzJyuoTcRk', 'coach'),
  ('Cadeira abdutora',              'Agachamento com mini band nos joelhos',                null,   'https://youtube.com/shorts/lJ5S6ZNAabk', 'coach'),
  ('Cadeira adutora',               'Adução com elástico',                                  null,   'https://youtube.com/shorts/1MQf3fMmCm8', 'coach'),
  ('Panturrilha máquina',           'Panturrilha em pé',                                    null,   null,                                      'coach'),
  ('Prancha lateral mão no chão',   'Prancha lateral mão no chão',                          null,   null,                                      'coach'),
  ('Prancha',                       'Prancha',                                              null,   null,                                      'coach'),
  ('Supino máquina',                'Flexão de braço',                                      null,   null,                                      'coach'),
  ('Supino na polia',               'Flexão de braço com pausa',                            null,   null,                                      'herdado'),
  ('Puxada frente pegada supinada', 'Puxada com elástico',                                  null,   'https://youtube.com/shorts/2TIqmxPepKQ', 'coach'),
  ('Puxada frente pegada aberta',   'Puxada com elástico',                                  null,   'https://youtube.com/shorts/2TIqmxPepKQ', 'herdado'),
  ('Desenvolvimento máquina',       'Desenvolvimento com elástico',                         null,   'https://youtube.com/shorts/8CnFe-1YuZI', 'coach'),
  ('Remada máquina',                'Remada com elástico',                                  null,   'https://youtube.com/shorts/4_s5f9O54lU', 'coach'),
  ('Tríceps na polia',              'Tríceps banco (cadeira) ou elástico',                  null,   'https://youtube.com/shorts/b2pDnYsUpu0', 'coach'),
  ('Rosca direta no cabo',          'Rosca com elástico',                                   null,   'https://youtube.com/shorts/ogyezynh-DU', 'coach'),
  ('Abdominal reto com carga',      'Abdominal sem carga ou com mochila',                   null,   null,                                      'sugestao'),
  ('Elevação lateral com halteres', 'Elevação lateral com elástico pisando no tubo',        null,   null,                                      'sugestao'),
  ('Elevação pélvica máquina',      'Elevação pélvica no chão com mini band acima dos joelhos', null, null,                                    'sugestao')
) as v(exercicio, nome, series_reps_casa, video_url, origem)
join auth.users u on lower(u.email) = 'juca@segurocomjuca.com'
join public.treino_exercicios x on x.owner = u.id and x.nome = v.exercicio
on conflict (exercicio_id) do nothing;

-- 3) Treinos
insert into public.treino_treinos (owner, nome, duracao_min, duracao_max, familia, foco)
select u.id, t.*
from (values
  ('Inferiores (Gustavo)',          35, 45, 'longo', 'Quadríceps, posteriores, glúteos e panturrilhas — força, estabilidade, resistência.'),
  ('Superiores (Gustavo)',          45, 55, 'longo', 'Peitoral, costas, ombros e braços — postura, equilíbrio, definição.'),
  ('Gustavo · Peito (07/10)',       20, 25, 'curto', 'Superiores, empurrar + puxar, sessão curta.'),
  ('Gustavo · Inferiores (07/10)',  20, 25, 'curto', 'Hipertrofia, execução controlada, progressão gradual, atenção ao tornozelo direito.'),
  ('Gustavo · Fullbody (07/10)',    20, 25, 'curto', 'Repete exercícios da semana como 2º estímulo.')
) as t(nome, duracao_min, duracao_max, familia, foco)
join auth.users u on lower(u.email) = 'juca@segurocomjuca.com'
on conflict (owner, nome) do nothing;

-- 4) Itens das fichas
insert into public.treino_itens (owner, treino_id, ordem, exercicio_id, series, alvo, tecnica, obs)
select u.id, t.id, i.ordem, x.id, i.series, i.alvo, i.tecnica, i.obs
from (values
  ('Inferiores (Gustavo)',         1, 'Leg press horizontal',          4, '12',       null::text,   null::text),
  ('Inferiores (Gustavo)',         2, 'Cadeira extensora',             3, '12',       null,         null),
  ('Inferiores (Gustavo)',         3, 'Cadeira flexora',               3, '12',       null,         null),
  ('Inferiores (Gustavo)',         4, 'Cadeira abdutora',              3, '12',       null,         null),
  ('Inferiores (Gustavo)',         5, 'Cadeira adutora',               3, '12',       null,         null),
  ('Inferiores (Gustavo)',         6, 'Panturrilha máquina',           3, '12',       null,         null),
  ('Inferiores (Gustavo)',         7, 'Prancha lateral mão no chão',   3, '30s/lado', null,         null),
  ('Superiores (Gustavo)',         1, 'Supino máquina',                3, '12',       null,         null),
  ('Superiores (Gustavo)',         2, 'Puxada frente pegada supinada', 3, '12',       null,         null),
  ('Superiores (Gustavo)',         3, 'Desenvolvimento máquina',       3, '12',       null,         null),
  ('Superiores (Gustavo)',         4, 'Remada máquina',                3, '12',       null,         null),
  ('Superiores (Gustavo)',         5, 'Tríceps na polia',              3, '12',       null,         null),
  ('Superiores (Gustavo)',         6, 'Rosca direta no cabo',          3, '12',       null,         null),
  ('Superiores (Gustavo)',         7, 'Abdominal reto com carga',      3, '30',       null,         null),
  ('Superiores (Gustavo)',         8, 'Prancha',                       3, '60s',      null,         null),
  ('Gustavo · Peito (07/10)',      1, 'Supino máquina',                4, '12',       null,         null),
  ('Gustavo · Peito (07/10)',      2, 'Puxada frente pegada aberta',   4, '12',       null,         null),
  ('Gustavo · Peito (07/10)',      3, 'Remada máquina',                4, '12',       null,         null),
  ('Gustavo · Peito (07/10)',      4, 'Elevação lateral com halteres', 4, '8',        'drop',       '8 pesado → baixa a carga → continua até 15'),
  ('Gustavo · Inferiores (07/10)', 1, 'Leg press 45°',                 4, '12',       null,         null),
  ('Gustavo · Inferiores (07/10)', 2, 'Cadeira flexora',               3, '4 blocos × 4', 'cluster', '15s entre blocos, 60s entre séries'),
  ('Gustavo · Inferiores (07/10)', 3, 'Elevação pélvica máquina',      4, '12',       'progressao', 'Sobe a carga a cada série, mesmas reps'),
  ('Gustavo · Inferiores (07/10)', 4, 'Panturrilha máquina',           4, '12',       null,         null),
  ('Gustavo · Fullbody (07/10)',   1, 'Leg press 45°',                 4, '12',       null,         null),
  ('Gustavo · Fullbody (07/10)',   2, 'Supino na polia',               4, '12',       'ponto_zero', 'Pausa 2s antes de cada repetição'),
  ('Gustavo · Fullbody (07/10)',   3, 'Cadeira flexora',               4, '12',       null,         null),
  ('Gustavo · Fullbody (07/10)',   4, 'Remada máquina',                4, '12',       null,         null)
) as i(treino, ordem, exercicio, series, alvo, tecnica, obs)
join auth.users u on lower(u.email) = 'juca@segurocomjuca.com'
join public.treino_treinos    t on t.owner = u.id and t.nome = i.treino
join public.treino_exercicios x on x.owner = u.id and x.nome = i.exercicio
on conflict (treino_id, ordem) do nothing;

-- ----- DOWN (reversão) -----
-- drop table if exists public.treino_series, public.treino_sessoes, public.treino_itens,
--   public.treino_treinos, public.treino_variacoes_casa, public.treino_exercicios;

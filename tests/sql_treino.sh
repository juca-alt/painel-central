#!/usr/bin/env bash
# Prova a migration treino.sql num Postgres local descartável (T1 do app de Treino):
#  - roda 2× → sem erro e sem duplicar: 5 treinos, 27 itens, 20 exercícios, 20 variações
#  - dados que as telas vão mostrar: casa do Inferiores, origem 'herdado', 4 alertas, tempo nas pranchas
#  - RLS ligado + 1 policy em cada tabela; anon não lê; outro usuário vê 0
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PGBIN=$(ls -d /usr/lib/postgresql/*/bin | head -1)
D=$(mktemp -d); PORT=54330
cleanup(){ "$PGBIN/pg_ctl" -D "$D" stop -m immediate >/dev/null 2>&1 || true; rm -rf "$D"; }
trap cleanup EXIT
run_as(){ if [ "$(id -u)" = 0 ]; then chown -R postgres "$D"; su postgres -c "$*"; else eval "$*"; fi; }
run_as "$PGBIN/initdb -D $D -A trust -U postgres >/dev/null"
run_as "$PGBIN/pg_ctl -D $D -o '-p $PORT -k $D -c listen_addresses=' -l $D/log start >/dev/null"
PSQL="$PGBIN/psql -v ON_ERROR_STOP=1 -q -h $D -p $PORT -U postgres -d postgres"
# --- stub do ambiente Supabase: roles, schema auth, auth.uid(), auth.users ---
$PSQL <<'SQL'
create role anon nologin; create role authenticated nologin;
create schema auth;
create table auth.users(id uuid primary key default gen_random_uuid(), email text);
create or replace function auth.uid() returns uuid language sql stable as
  $$ select nullif(current_setting('request.jwt.claim.sub', true),'')::uuid $$;
insert into auth.users(id,email) values ('11111111-1111-1111-1111-111111111111','juca@segurocomjuca.com');
SQL
$PSQL -f "$ROOT/sql/treino.sql"
$PSQL -f "$ROOT/sql/treino.sql"   # 2ª rodada: tem que passar limpo
q(){ $PSQL -tAc "$1"; }
eq(){ [ "$2" = "$3" ] || { echo "FALHA: $1 — esperado [$3], veio [$2]"; exit 1; }; }

# Aceite 1: contagens exatas após 2 rodadas
eq "treinos"   "$(q 'select count(*) from public.treino_treinos')"        5
eq "itens"     "$(q 'select count(*) from public.treino_itens')"          27
eq "exercicios" "$(q 'select count(*) from public.treino_exercicios')"    20
eq "variacoes" "$(q 'select count(*) from public.treino_variacoes_casa')" 20

# Aceite 2: Inferiores (Gustavo), item 1, modo casa → Agachamento simples 3×20
eq "casa Inferiores #1" "$(q "select v.nome||' | '||v.series_reps_casa from public.treino_itens i
  join public.treino_treinos t on t.id=i.treino_id join public.treino_variacoes_casa v on v.exercicio_id=i.exercicio_id
  where t.nome='Inferiores (Gustavo)' and i.ordem=1")" "Agachamento simples | 3×20"

# Aceite 3: Peito (07/10), item 2, modo casa → Puxada com elástico, origem herdado
eq "casa Peito #2" "$(q "select v.nome||' | '||v.origem from public.treino_itens i
  join public.treino_treinos t on t.id=i.treino_id join public.treino_variacoes_casa v on v.exercicio_id=i.exercicio_id
  where t.nome='Gustavo · Peito (07/10)' and i.ordem=2")" "Puxada com elástico | herdado"

# Aceite 4: exatamente 4 exercícios com alerta
eq "alertas" "$(q "select string_agg(nome, ',' order by nome) from public.treino_exercicios where alerta is not null")" \
  "Cadeira extensora,Leg press 45°,Leg press horizontal,Panturrilha máquina"

# Aceite 5: pranchas medem tempo (e só elas)
eq "tempo" "$(q "select string_agg(nome, ',' order by nome) from public.treino_exercicios where tipo_medida='tempo'")" \
  "Prancha,Prancha lateral mão no chão"

# Toda ficha tem ordem contínua 1..n; todo exercício tem variação; vídeos são shorts do YouTube
eq "ordem contínua" "$(q "select count(*) from (select treino_id from public.treino_itens group by treino_id having max(ordem)<>count(*)) z")" 0
eq "sem variação" "$(q "select count(*) from public.treino_exercicios x left join public.treino_variacoes_casa v on v.exercicio_id=x.id where v.id is null")" 0
eq "vídeos" "$(q "select count(*) from public.treino_variacoes_casa where video_url is not null and video_url !~ '^https://youtube\.com/shorts/[A-Za-z0-9_-]{11}$'")" 0

# Segurança: RLS + 1 policy em cada tabela; anon sem leitura; isolamento por dono
for t in treino_exercicios treino_variacoes_casa treino_treinos treino_itens treino_sessoes treino_series; do
  eq "RLS $t"    "$(q "select relrowsecurity from pg_class where oid='public.$t'::regclass")" t
  eq "policy $t" "$(q "select count(*) from pg_policies where tablename='$t'")" 1
  eq "anon $t"   "$(q "select has_table_privilege('anon','public.$t','select')")" f
done
eq "dono vê"  "$(q "set role authenticated; set request.jwt.claim.sub='11111111-1111-1111-1111-111111111111'; select count(*) from public.treino_itens")" 27
eq "outro vê" "$(q "set role authenticated; set request.jwt.claim.sub='22222222-2222-2222-2222-222222222222'; select count(*) from public.treino_itens")" 0

# Fluxo que a Tela C vai usar: dono cria sessão + série via role authenticated (owner por default)
q "set role authenticated; set request.jwt.claim.sub='11111111-1111-1111-1111-111111111111';
   with s as (insert into public.treino_sessoes(treino_id, modo)
              select id,'academia' from public.treino_treinos where nome='Gustavo · Fullbody (07/10)' returning id)
   insert into public.treino_series(sessao_id, treino_item_id, n_serie, carga_kg, reps, status)
   select s.id, i.id, 1, 35, 12, 'feito' from s, public.treino_itens i
   join public.treino_treinos t on t.id=i.treino_id where t.nome='Gustavo · Fullbody (07/10)' and i.ordem=4" >/dev/null
eq "série gravada" "$(q 'select count(*) from public.treino_series')" 1

# Checks de domínio
U="'11111111-1111-1111-1111-111111111111'"
if q "insert into public.treino_exercicios(owner,nome,tipo_medida) values ($U,'x','peso')" 2>/dev/null; then echo "FALHA: tipo_medida inválido aceito"; exit 1; fi
if q "insert into public.treino_sessoes(owner,treino_id,modo) select $U,id,'rua' from public.treino_treinos limit 1" 2>/dev/null; then echo "FALHA: modo inválido aceito"; exit 1; fi
if q "update public.treino_itens set tecnica='superset' where ordem=1" 2>/dev/null; then echo "FALHA: técnica inválida aceita"; exit 1; fi
echo "SQL OK: treino idempotente (5/27/20/20), aceites 1–5 no dado, RLS/anon/checks corretos"

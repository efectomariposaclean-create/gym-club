-- =====================================================================
--  GYM CLUB · Base de datos (Supabase)
--  Pegar TODO este archivo en Supabase → SQL Editor → New query → Run.
--  Se puede ejecutar más de una vez sin romper nada.
-- =====================================================================

create extension if not exists pgcrypto;

-- ---------- AJUSTES DEL RETO (una sola fila, la edita el capitán) ----------
create table if not exists public.ajustes (
  id            int primary key default 1 check (id = 1),
  nombre_reto   text    not null default 'GYM Club',
  anio          int     not null default extract(year from now())::int,
  codigo_grupo  text    not null default 'GYM2027',
  premio        text    not null default 'Parrillada en Pasiones (sin bebida)',
  precio_max    numeric not null default 0,
  correr_km     numeric not null default 8,
  correr_max_min numeric not null default 45,
  horas_voto    int     not null default 24,
  auto_validar  boolean not null default true,
  normas        text    not null default
'CHEQUEO TRIMESTRAL
1 punto por día entrenado. Al terminar cada trimestre se resetean los números.
El que menos días entrene en el trimestre paga la comida o cena pactada (sin bebida).
En caso de empate, queda por debajo quien lleve menos entrenamientos totales en el año.
SOLO CUENTA GYM O CORRER 8 km EN MENOS DE 45 minutos (45:00 no incluido).
Para que cuente el entreno tiene que haber foto en el momento, hecha desde la app.
Un compañero aprueba la foto. Si alguien la niega, se vota por mayoría en 24 horas.
Si nadie dice nada en 24 horas, el entreno queda validado.
NO CUENTAN OTROS DEPORTES NI ACTIVIDADES INDOOR O AL AIRE LIBRE.
No hay excusas.',
  actualizado   timestamptz not null default now()
);
insert into public.ajustes (id) values (1) on conflict (id) do nothing;
-- v3: fecha desde la que cuentan los puntos (antes es modo prueba)
alter table public.ajustes add column if not exists inicio date not null default '2027-01-01';

-- ---------- PERFILES (uno por persona del grupo) ----------
create table if not exists public.perfiles (
  id           uuid primary key references auth.users (id) on delete cascade,
  nombre       text not null check (char_length(nombre) between 1 and 40),
  apodo        text check (char_length(apodo) <= 24),
  foto         text,
  altura_cm    int  check (altura_cm between 120 and 230),
  nacimiento   int  check (nacimiento between 1940 and 2015),
  objetivo     text check (char_length(objetivo) <= 120),
  nivel        text default 'intermedio' check (nivel in ('principiante','intermedio','avanzado')),
  pesaje_dias  int  default 7 check (pesaje_dias in (7, 14)),
  peso_publico boolean not null default false,
  capitan      boolean not null default false,
  creado       timestamptz not null default now()
);

-- ¿Es del grupo? ¿Es capitán?  (security definer para usarlas dentro de las políticas)
create or replace function public.es_miembro() returns boolean
language sql stable security definer set search_path = public as
$$ select exists (select 1 from public.perfiles where id = auth.uid()) $$;

create or replace function public.es_capitan() returns boolean
language sql stable security definer set search_path = public as
$$ select exists (select 1 from public.perfiles where id = auth.uid() and capitan) $$;

-- Unirse al grupo con el código. El primero que entra queda como capitán.
create or replace function public.unirse(codigo text, nombre text) returns void
language plpgsql security definer set search_path = public as
$$
begin
  if auth.uid() is null then raise exception 'Inicia sesión primero'; end if;
  if exists (select 1 from perfiles where id = auth.uid()) then return; end if;
  if upper(trim(codigo)) <> (select upper(trim(codigo_grupo)) from ajustes where id = 1) then
    raise exception 'Código de grupo incorrecto';
  end if;
  insert into perfiles (id, nombre, capitan)
  values (auth.uid(), trim(nombre), not exists (select 1 from perfiles));
end
$$;
revoke all on function public.unirse(text, text) from public, anon;
grant execute on function public.unirse(text, text) to authenticated;

-- Solo el capitán puede nombrar o quitar capitanes
create or replace function public.proteger_capitan() returns trigger
language plpgsql security definer set search_path = public as
$$
begin
  if new.capitan is distinct from old.capitan and not public.es_capitan() then
    raise exception 'Solo el capitán puede cambiar quién es capitán';
  end if;
  return new;
end
$$;
drop trigger if exists proteger_capitan on public.perfiles;
create trigger proteger_capitan before update on public.perfiles
for each row execute function public.proteger_capitan();

-- ---------- ENTRENOS (1 punto por día y persona) ----------
create table if not exists public.entrenos (
  id        uuid primary key default gen_random_uuid(),
  usuario   uuid not null default auth.uid() references public.perfiles (id) on delete cascade,
  dia       date not null,
  tipo      text not null check (tipo in ('gym', 'correr')),
  foto      text not null,
  km        numeric check (km is null or km between 0 and 100),
  minutos   numeric check (minutos is null or minutos between 0 and 600),
  foto_app  text,
  nota      text check (char_length(nota) <= 140),
  creado    timestamptz not null default now(),
  unique (usuario, dia)
);
create index if not exists entrenos_dia on public.entrenos (dia);

-- ---------- VOTOS (aprobar / negar la foto de un compañero) ----------
create table if not exists public.votos (
  entreno  uuid not null references public.entrenos (id) on delete cascade,
  votante  uuid not null default auth.uid() references public.perfiles (id) on delete cascade,
  voto     boolean not null,
  creado   timestamptz not null default now(),
  primary key (entreno, votante)
);

-- Se puede votar solo dentro del plazo y nunca el entreno propio
create or replace function public.puede_votar(e uuid) returns boolean
language sql stable security definer set search_path = public as
$$
  select exists (
    select 1 from entrenos x, ajustes a
    where x.id = e and a.id = 1
      and x.usuario <> auth.uid()
      and now() < x.creado + make_interval(hours => a.horas_voto)
  )
$$;

-- ---------- PESO CORPORAL ----------
create table if not exists public.pesos (
  id       uuid primary key default gen_random_uuid(),
  usuario  uuid not null default auth.uid() references public.perfiles (id) on delete cascade,
  fecha    date not null default current_date,
  kg       numeric not null check (kg between 30 and 250),
  unique (usuario, fecha)
);

-- ---------- MARCAS EN MÁQUINAS ----------
create table if not exists public.marcas (
  id       uuid primary key default gen_random_uuid(),
  usuario  uuid not null default auth.uid() references public.perfiles (id) on delete cascade,
  maquina  text not null,
  fecha    date not null default current_date,
  kg       numeric not null check (kg between 0 and 600),
  reps     int not null check (reps between 1 and 50),
  series   int not null default 3 check (series between 1 and 10),
  creado   timestamptz not null default now()
);
create index if not exists marcas_usuario on public.marcas (usuario, maquina);
-- v2: cada serie con sus kilos y repeticiones; repeticiones hasta 600 para plancha (segundos) y cardio
alter table public.marcas add column if not exists detalle jsonb;
alter table public.marcas drop constraint if exists marcas_reps_check;
alter table public.marcas add constraint marcas_reps_check check (reps between 1 and 600);
alter table public.marcas drop constraint if exists marcas_series_check;
alter table public.marcas add constraint marcas_series_check check (series between 1 and 12);

-- ---------- CHAT DEL GRUPO (v3) ----------
create table if not exists public.mensajes (
  id      uuid primary key default gen_random_uuid(),
  usuario uuid not null default auth.uid() references public.perfiles (id) on delete cascade,
  texto   text check (char_length(texto) <= 2000),
  foto    text,
  creado  timestamptz not null default now(),
  check (texto is not null or foto is not null)
);
create index if not exists mensajes_creado on public.mensajes (creado desc);

-- ---------- CENA / COMIDA DEL TRIMESTRE (v3) ----------
create table if not exists public.cenas (
  id        uuid primary key default gen_random_uuid(),
  anio      int not null,
  trimestre int not null check (trimestre between 1 and 4),
  perdedor  uuid not null references public.perfiles (id) on delete cascade,
  fecha     date,
  lugar     text check (char_length(lugar) <= 120),
  estado    text not null default 'abierta' check (estado in ('abierta','cerrada')),
  creado    timestamptz not null default now(),
  unique (anio, trimestre)
);
create table if not exists public.cena_fechas (
  id            uuid primary key default gen_random_uuid(),
  cena          uuid not null references public.cenas (id) on delete cascade,
  fecha         date not null check (extract(isodow from fecha) between 1 and 5),
  propuesta_por uuid not null default auth.uid() references public.perfiles (id) on delete cascade,
  creado        timestamptz not null default now(),
  unique (cena, fecha)
);
create table if not exists public.cena_votos (
  fecha   uuid not null references public.cena_fechas (id) on delete cascade,
  usuario uuid not null default auth.uid() references public.perfiles (id) on delete cascade,
  puede   boolean not null,
  creado  timestamptz not null default now(),
  primary key (fecha, usuario)
);

-- ---------- PLAN DE ENTRENO DE CADA UNO (v2) ----------
create table if not exists public.planes (
  usuario     uuid primary key default auth.uid() references public.perfiles (id) on delete cascade,
  objetivo    text not null check (objetivo in ('musculo','adelgazar','fuerza','forma')),
  dias        int not null check (dias between 1 and 7),
  datos       jsonb not null default '{}'::jsonb,
  actualizado timestamptz not null default now()
);

-- ---------- RETOS PERSONALES ----------
create table if not exists public.retos (
  id           uuid primary key default gen_random_uuid(),
  usuario      uuid not null default auth.uid() references public.perfiles (id) on delete cascade,
  maquina      text not null,
  objetivo_kg  numeric not null check (objetivo_kg between 0 and 600),
  reps         int not null check (reps between 1 and 50),
  limite       date not null,
  cumplido     boolean not null default false,
  creado       timestamptz not null default now()
);

-- ---------- PUNTOS EXTRA / CORRECCIONES (solo capitán) ----------
create table if not exists public.puntos_extra (
  id         uuid primary key default gen_random_uuid(),
  usuario    uuid not null references public.perfiles (id) on delete cascade,
  anio       int not null,
  trimestre  int not null check (trimestre between 1 and 4),
  puntos     int not null check (puntos between -100 and 100),
  motivo     text check (char_length(motivo) <= 120),
  creado     timestamptz not null default now()
);

-- ---------- CIERRES DE TRIMESTRE (quién paga) ----------
create table if not exists public.cierres (
  anio       int not null,
  trimestre  int not null check (trimestre between 1 and 4),
  perdedor   uuid references public.perfiles (id) on delete set null,
  lugar      text check (char_length(lugar) <= 80),
  importe    numeric,
  pagado     boolean not null default false,
  creado     timestamptz not null default now(),
  primary key (anio, trimestre)
);

-- =====================================================================
--  SEGURIDAD (RLS): solo los del grupo ven y tocan los datos
-- =====================================================================
alter table public.ajustes      enable row level security;
alter table public.perfiles     enable row level security;
alter table public.entrenos     enable row level security;
alter table public.votos        enable row level security;
alter table public.pesos        enable row level security;
alter table public.marcas       enable row level security;
alter table public.retos        enable row level security;
alter table public.puntos_extra enable row level security;
alter table public.cierres      enable row level security;
alter table public.planes       enable row level security;
alter table public.mensajes     enable row level security;
alter table public.cenas        enable row level security;
alter table public.cena_fechas  enable row level security;
alter table public.cena_votos   enable row level security;

do $$ declare r record; begin
  for r in select policyname, tablename from pg_policies where schemaname = 'public'
    and tablename in ('ajustes','perfiles','entrenos','votos','pesos','marcas','retos','puntos_extra','cierres','planes','mensajes','cenas','cena_fechas','cena_votos')
  loop execute format('drop policy if exists %I on public.%I', r.policyname, r.tablename); end loop;
end $$;

create policy ajustes_ver   on public.ajustes for select to authenticated using (public.es_miembro());
create policy ajustes_editar on public.ajustes for update to authenticated using (public.es_capitan()) with check (public.es_capitan());

create policy perfiles_ver    on public.perfiles for select to authenticated using (public.es_miembro());
create policy perfiles_editar on public.perfiles for update to authenticated
  using (id = auth.uid() or public.es_capitan()) with check (id = auth.uid() or public.es_capitan());

create policy entrenos_ver on public.entrenos for select to authenticated using (public.es_miembro());
create policy entrenos_crear on public.entrenos for insert to authenticated with check (
  public.es_miembro() and usuario = auth.uid()
  and dia between current_date - 1 and current_date + 1);
create policy entrenos_borrar on public.entrenos for delete to authenticated using (
  public.es_capitan()
  or (usuario = auth.uid() and not exists (select 1 from public.votos v where v.entreno = id)));

create policy votos_ver on public.votos for select to authenticated using (public.es_miembro());
create policy votos_crear on public.votos for insert to authenticated
  with check (public.es_miembro() and votante = auth.uid() and public.puede_votar(entreno));
create policy votos_cambiar on public.votos for update to authenticated
  using (votante = auth.uid()) with check (votante = auth.uid() and public.puede_votar(entreno));

-- v4: el peso lo ve todo el grupo (para la fuerza relativa)
create policy pesos_ver on public.pesos for select to authenticated using (public.es_miembro());
create policy pesos_crear  on public.pesos for insert to authenticated with check (usuario = auth.uid() and public.es_miembro());
create policy pesos_editar on public.pesos for update to authenticated using (usuario = auth.uid()) with check (usuario = auth.uid());
create policy pesos_borrar on public.pesos for delete to authenticated using (usuario = auth.uid());

create policy marcas_ver    on public.marcas for select to authenticated using (public.es_miembro());
create policy marcas_crear  on public.marcas for insert to authenticated with check (usuario = auth.uid() and public.es_miembro());
create policy marcas_borrar on public.marcas for delete to authenticated using (usuario = auth.uid());

create policy planes_ver   on public.planes for select to authenticated using (public.es_miembro());
create policy mensajes_ver    on public.mensajes for select to authenticated using (public.es_miembro());
create policy mensajes_crear  on public.mensajes for insert to authenticated with check (usuario = auth.uid() and public.es_miembro());
create policy mensajes_borrar on public.mensajes for delete to authenticated using (usuario = auth.uid() or public.es_capitan());

create policy cenas_ver    on public.cenas for select to authenticated using (public.es_miembro());
create policy cenas_crear  on public.cenas for insert to authenticated with check (public.es_miembro());
create policy cenas_editar on public.cenas for update to authenticated using (public.es_capitan() or perdedor = auth.uid()) with check (public.es_capitan() or perdedor = auth.uid());
create policy cenas_borrar on public.cenas for delete to authenticated using (public.es_capitan());

create policy cena_fechas_ver    on public.cena_fechas for select to authenticated using (public.es_miembro());
create policy cena_fechas_crear  on public.cena_fechas for insert to authenticated with check (propuesta_por = auth.uid() and public.es_miembro() and fecha > current_date);
create policy cena_fechas_borrar on public.cena_fechas for delete to authenticated using (propuesta_por = auth.uid() or public.es_capitan());

create policy cena_votos_ver on public.cena_votos for select to authenticated using (public.es_miembro());
create policy cena_votos_mio on public.cena_votos for all to authenticated using (usuario = auth.uid()) with check (usuario = auth.uid() and public.es_miembro());

create policy planes_mio   on public.planes for all to authenticated using (usuario = auth.uid()) with check (usuario = auth.uid() and public.es_miembro());

create policy retos_ver    on public.retos for select to authenticated using (public.es_miembro());
create policy retos_crear  on public.retos for insert to authenticated with check (usuario = auth.uid() and public.es_miembro());
create policy retos_editar on public.retos for update to authenticated using (usuario = auth.uid()) with check (usuario = auth.uid());
create policy retos_borrar on public.retos for delete to authenticated using (usuario = auth.uid());

create policy extra_ver on public.puntos_extra for select to authenticated using (public.es_miembro());
create policy extra_cap on public.puntos_extra for all to authenticated using (public.es_capitan()) with check (public.es_capitan());

create policy cierres_ver on public.cierres for select to authenticated using (public.es_miembro());
create policy cierres_cap on public.cierres for all to authenticated using (public.es_capitan()) with check (public.es_capitan());

-- =====================================================================
--  FOTOS: «pruebas» (privado, fotos de entreno) y «avatares» (fotos de perfil)
-- =====================================================================
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('pruebas', 'pruebas', false, 3145728, array['image/jpeg','image/png','image/webp'])
on conflict (id) do nothing;
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avatares', 'avatares', true, 1048576, array['image/jpeg','image/png','image/webp'])
on conflict (id) do nothing;

drop policy if exists "gym pruebas ver"    on storage.objects;
drop policy if exists "gym pruebas subir"  on storage.objects;
drop policy if exists "gym pruebas borrar" on storage.objects;
drop policy if exists "gym avatares subir" on storage.objects;
drop policy if exists "gym avatares cambiar" on storage.objects;

create policy "gym pruebas ver" on storage.objects for select to authenticated
  using (bucket_id = 'pruebas' and public.es_miembro());
create policy "gym pruebas subir" on storage.objects for insert to authenticated
  with check (bucket_id = 'pruebas' and public.es_miembro() and (storage.foldername(name))[1] = auth.uid()::text);
create policy "gym pruebas borrar" on storage.objects for delete to authenticated
  using (bucket_id = 'pruebas' and (storage.foldername(name))[1] = auth.uid()::text);
create policy "gym avatares subir" on storage.objects for insert to authenticated
  with check (bucket_id = 'avatares' and public.es_miembro() and (storage.foldername(name))[1] = auth.uid()::text);
create policy "gym avatares cambiar" on storage.objects for update to authenticated
  using (bucket_id = 'avatares' and (storage.foldername(name))[1] = auth.uid()::text);

-- Listo. Ahora entra en la app, crea tu cuenta con el código del grupo
-- (por defecto GYM2027; el capitán lo cambia en Ajustes).

-- ---------- TIEMPO REAL: el chat, los entrenos y la cena se actualizan solos ----------
do $$ declare t text; begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    foreach t in array array['mensajes','entrenos','votos','cenas','cena_fechas','cena_votos'] loop
      begin execute format('alter publication supabase_realtime add table public.%I', t);
      exception when duplicate_object then null; end;
    end loop;
  end if;
end $$;

alter table public.planes drop constraint if exists planes_dias_check;
alter table public.planes add constraint planes_dias_check check (dias between 1 and 7);

-- ---------- PERMISOS DE LA API (por si el proyecto no los da solos) ----------
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant execute on all functions in schema public to authenticated;

-- ---------- v6: TIEMPO EN EL GYM (hora de entrada y de salida de cada entreno) ----------
create table if not exists public.sesiones (
  id         uuid primary key default gen_random_uuid(),
  usuario    uuid not null default auth.uid() references public.perfiles (id) on delete cascade,
  dia        date not null default current_date,
  inicio     timestamptz not null default now(),
  fin        timestamptz,
  minutos    int check (minutos between 0 and 600),
  tipo       text not null default 'libre',
  nombre     text,
  ejercicios int not null default 0,
  creado     timestamptz not null default now()
);
create index if not exists sesiones_usuario on public.sesiones (usuario, inicio);
alter table public.sesiones enable row level security;
drop policy if exists sesiones_ver on public.sesiones;
drop policy if exists sesiones_crear on public.sesiones;
drop policy if exists sesiones_editar on public.sesiones;
drop policy if exists sesiones_borrar on public.sesiones;
create policy sesiones_ver    on public.sesiones for select to authenticated using (public.es_miembro());
create policy sesiones_crear  on public.sesiones for insert to authenticated with check (usuario = auth.uid() and public.es_miembro());
create policy sesiones_editar on public.sesiones for update to authenticated using (usuario = auth.uid()) with check (usuario = auth.uid());
create policy sesiones_borrar on public.sesiones for delete to authenticated using (usuario = auth.uid());
grant select, insert, update, delete on public.sesiones to authenticated;
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    begin alter publication supabase_realtime add table public.sesiones; exception when duplicate_object then null; end;
  end if;
end $$;

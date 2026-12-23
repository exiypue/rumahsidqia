-- Sistem kos: database dan aturan akses untuk Supabase.
-- Jalankan sekali di SQL Editor pada proyek Supabase yang baru.
-- Yang login hanya pemilik (tabel owners) dan penjaga (tabel guards). Umum dan penghuni tidak punya akun.
-- Penghuni dikenali dari kamar + nama depan + kode 3 angka yang dibuat otomatis saat datanya dimasukkan.

create table public.owners (user_id uuid primary key references auth.users(id) on delete cascade);

create table public.settings (
  id int primary key default 1 check (id = 1),
  brand text not null default '', wa text not null default '',
  warn_days int not null default 7 check (warn_days between 1 and 30)
);
create table public.pay_info (id int primary key default 1 check (id = 1), bank text not null default '');

create table public.units (
  id uuid primary key default gen_random_uuid(), name text not null, type text not null default 'Campur',
  address text not null default '', maps_url text not null default '',
  facilities text not null default '', descr text not null default ''
);
-- Tipe kamar per rumah kos. Bedanya di harga dan fasilitas.
create table public.room_types (
  id uuid primary key default gen_random_uuid(),
  unit_id uuid not null references public.units(id) on delete cascade,
  name text not null, price numeric not null default 0 check (price >= 0),
  facilities text not null default '', unique (unit_id, name), unique (id, unit_id)
);
create table public.rooms (
  id uuid primary key default gen_random_uuid(),
  unit_id uuid not null references public.units(id) on delete cascade,
  no text not null, type_id uuid, price numeric check (price >= 0),  -- harga kosong = ikut harga tipe
  note text not null default '', repair boolean not null default false, cleaned_on date, unique (unit_id, no),
  foreign key (type_id, unit_id) references public.room_types (id, unit_id)
);
create table public.photos (
  id uuid primary key default gen_random_uuid(),
  unit_id uuid not null references public.units(id) on delete cascade,
  room_id uuid references public.rooms(id) on delete cascade,
  type_id uuid references public.room_types(id) on delete cascade,
  path text not null, created_at timestamptz not null default now()
);
create table public.tenants (
  id uuid primary key default gen_random_uuid(),
  room_id uuid not null references public.rooms(id) on delete restrict,
  name text not null, phone text not null default '',
  start_date date not null, end_date date check (end_date is null or end_date >= start_date),
  rent numeric not null check (rent >= 0), deposit numeric not null default 0,
  bill_from text not null check (bill_from ~ '^\d{4}-(0[1-9]|1[0-2])$')
);
create index on public.tenants (room_id);
create table public.payments (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade,
  period text not null check (period ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  bill numeric not null check (bill >= 0), amount numeric not null check (amount > 0),
  paid_on date not null, method text not null default 'Transfer', note text not null default '',
  proof_path text, sender text not null default '', status text not null default 'menunggu' check (status in ('menunggu','lunas','ditolak')),
  reason text not null default '', created_at timestamptz not null default now()
);
create index on public.payments (tenant_id, period);
create unique index satu_bukti_menunggu on public.payments (tenant_id, period) where status = 'menunggu';
create table public.tenant_codes (
  tenant_id uuid primary key references public.tenants(id) on delete cascade, code text not null
);
create table public.upload_tickets (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references public.tenants(id) on delete cascade, created_at timestamptz not null default now()
);
create table public.code_attempts (room_id uuid not null, at timestamptz not null default now());
create index on public.code_attempts (room_id, at);

-- Penjaga: unit kosong = semua unit. Bila unitnya dihapus, akses penjaganya ikut hilang.
create table public.guards (
  user_id uuid primary key references auth.users(id) on delete cascade, email text not null,
  name text not null, phone text not null default '', unit_id uuid references public.units(id) on delete cascade
);

insert into public.settings (id) values (1);
insert into public.pay_info (id) values (1);

-- ---------- fungsi ----------
create function public.today_wib() returns date language sql stable set search_path = ''
as $$ select (now() at time zone 'Asia/Jakarta')::date $$;

create function public.is_owner() returns boolean language sql stable security definer set search_path = ''
as $$ select exists (select 1 from public.owners where user_id = auth.uid()) $$;

create function public.jaga_unit(p_unit uuid) returns boolean language sql stable security definer set search_path = ''
as $$ select public.is_owner() or exists (select 1 from public.guards where user_id = auth.uid() and (unit_id is null or unit_id = p_unit)) $$;

create function public.peran() returns text language sql stable security definer set search_path = ''
as $$ select case when public.is_owner() then 'pemilik' when exists (select 1 from public.guards where user_id = auth.uid()) then 'penjaga' else 'umum' end $$;

-- Daftar kerja penjaga: siapa di kamar, kapan kosong, dan mana yang perlu dibersihkan. Tanpa data uang dan nomor telepon.
create function public.kamar_kerja() returns table (room_id uuid, occupant text, end_date date, vacated date, dirty boolean, next_start date)
language sql stable security definer set search_path = '' as $$
  select r.id, c.name, c.end_date, l.d,
    l.d is not null and (r.cleaned_on is null or r.cleaned_on < l.d) and (c.id is null or c.start_date = public.today_wib()),
    (select min(t.start_date) from public.tenants t where t.room_id = r.id and t.start_date > public.today_wib())
  from public.rooms r
  left join lateral (select * from public.tenants t where t.room_id = r.id and t.start_date <= public.today_wib()
    and (t.end_date is null or t.end_date > public.today_wib()) order by t.start_date desc limit 1) c on true
  left join lateral (select max(t.end_date) as d from public.tenants t where t.room_id = r.id and t.end_date <= public.today_wib()) l on true
  where public.jaga_unit(r.unit_id)
$$;

create function public.tandai_bersih(p_room uuid) returns void language plpgsql security definer set search_path = '' as $$
begin
  update public.rooms set cleaned_on = public.today_wib() where id = p_room and public.jaga_unit(unit_id);
  if not found then raise exception 'Akun ini tidak punya akses ke kamar itu.'; end if;
end $$;

-- Pemilik mendaftarkan penjaga. Akunnya dibuat dulu di Supabase, Authentication, Users.
create function public.simpan_penjaga(p_email text, p_name text, p_phone text, p_unit uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid;
begin
  if not public.is_owner() then raise exception 'Hanya pemilik yang bisa mengatur penjaga.'; end if;
  select id into u from auth.users where lower(email) = lower(trim(p_email));
  if u is null then raise exception 'Akun dengan email itu belum ada. Buat dulu di Supabase, menu Authentication, Users.'; end if;
  if exists (select 1 from public.owners where user_id = u) then raise exception 'Email itu milik akun pemilik.'; end if;
  insert into public.guards values (u, lower(trim(p_email)), p_name, p_phone, p_unit)
  on conflict (user_id) do update set name = excluded.name, phone = excluded.phone, unit_id = excluded.unit_id;
end $$;

-- Status kamar untuk umum, tanpa membuka data penghuni.
create function public.room_status() returns table (room_id uuid, status text, free_from date)
language sql stable security definer set search_path = '' as $$
  select r.id,
    case when t.id is not null and t.end_date is null then 'isi'
         when t.id is not null then 'akan'
         when r.repair then 'rusak' else 'kosong' end,
    t.end_date
  from public.rooms r
  left join lateral (
    select x.id, x.end_date from public.tenants x
    where x.room_id = r.id and (x.end_date is null or x.end_date > public.today_wib())
    order by x.end_date desc nulls first limit 1
  ) t on true
$$;

-- Satu kamar tidak boleh ditempati dua orang pada tanggal yang sama.
create function public.cek_kamar() returns trigger language plpgsql set search_path = '' as $$
begin
  perform 1 from public.rooms where id = new.room_id for update;
  if exists (select 1 from public.tenants t where t.room_id = new.room_id and t.id <> new.id
    and t.start_date < coalesce(new.end_date, 'infinity'::date)
    and new.start_date < coalesce(t.end_date, 'infinity'::date)) then
    raise exception 'Kamar itu masih ditempati penghuni lain pada tanggal tersebut.';
  end if;
  return new;
end $$;
create trigger cek_kamar before insert or update of room_id, start_date, end_date on public.tenants
for each row execute function public.cek_kamar();

-- Kode penghuni: dibuat sekali saat penghuni dimasukkan. Pemilik bisa menggantinya bila bocor.
create function public.kode_acak(p_room uuid) returns text language plpgsql volatile set search_path = '' as $$
declare c text;
begin
  loop
    c := (100 + ('x' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 7))::bit(28)::int % 900)::text;
    exit when not exists (select 1 from public.tenant_codes k join public.tenants t on t.id = k.tenant_id where t.room_id = p_room and k.code = c);
  end loop;
  return c;
end $$;

create function public.buat_kode() returns trigger language plpgsql security definer set search_path = '' as $$
begin insert into public.tenant_codes values (new.id, public.kode_acak(new.room_id)); return new; end $$;
create trigger buat_kode after insert on public.tenants for each row execute function public.buat_kode();

create function public.ganti_kode(p_tenant uuid) returns text language plpgsql security definer set search_path = '' as $$
declare r uuid; c text;
begin
  if not public.is_owner() then raise exception 'Hanya pemilik yang bisa mengganti kode.'; end if;
  select room_id into r from public.tenants where id = p_tenant;
  c := public.kode_acak(r);
  update public.tenant_codes set code = c where tenant_id = p_tenant;
  delete from public.code_attempts where room_id = r;  -- sekaligus membuka kunci kamar
  return c;
end $$;

-- Mencocokkan kamar + nama depan + kode. Kode 3 angka mudah ditebak, jadi percobaan dibatasi ketat:
-- 5 kali salah dalam 15 menit, atau 20 kali dalam sehari, mengunci kamar itu sementara.
create function public.cek_kode(p_room uuid, p_name text, p_code text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare t uuid;
begin
  perform pg_advisory_xact_lock(hashtext(p_room::text));
  if (select count(*) from public.code_attempts where room_id = p_room and at > now() - interval '15 minutes') >= 5 then
    return jsonb_build_object('error', 'Terlalu banyak percobaan. Coba lagi 15 menit lagi.');
  end if;
  if (select count(*) from public.code_attempts where room_id = p_room and at > now() - interval '1 day') >= 20 then
    return jsonb_build_object('error', 'Kamar ini dikunci sementara. Hubungi pemilik kos.');
  end if;
  select c.tenant_id into t from public.tenant_codes c join public.tenants x on x.id = c.tenant_id
  where x.room_id = p_room and c.code = regexp_replace(coalesce(p_code, ''), '\D', '', 'g')
    and lower(split_part(trim(x.name), ' ', 1)) = lower(split_part(trim(coalesce(p_name, '')), ' ', 1))
  order by x.start_date desc limit 1;
  if t is null then
    delete from public.code_attempts where at < now() - interval '1 day';
    if exists (select 1 from public.rooms where id = p_room) then insert into public.code_attempts (room_id) values (p_room); end if;
    return jsonb_build_object('error', 'Nama, kamar, dan kode tidak cocok. Periksa lagi, atau tanya pemilik.');
  end if;
  return jsonb_build_object('id', t);
end $$;

-- Tagihan yang belum lunas, dari bulan pertama sampai 12 bulan ke depan.
create function public.tagihan(p_tenant uuid) returns table (period text, due date, sisa numeric, menunggu boolean)
language sql stable security definer set search_path = '' as $$
  with t as (select * from public.tenants where id = p_tenant),
  m as (
    select t.*, d::date as awal from t, generate_series(
      greatest(date_trunc('month', t.start_date::timestamp), to_date(t.bill_from, 'YYYY-MM')::timestamp),
      date_trunc('month', public.today_wib()::timestamp) + interval '12 months', interval '1 month') d
  ), b as (
    select m.id, m.rent, m.end_date, to_char(m.awal, 'YYYY-MM') as period,
      m.awal + least(extract(day from m.start_date)::int, extract(day from m.awal + interval '1 month' - interval '1 day')::int) - 1 as due from m
  ), h as (
    select b.period, b.due,
      coalesce((select p.bill from public.payments p where p.tenant_id = b.id and p.period = b.period and p.status = 'lunas' order by p.created_at desc limit 1), b.rent)
      - coalesce((select sum(p.amount) from public.payments p where p.tenant_id = b.id and p.period = b.period and p.status = 'lunas'), 0) as sisa,
      exists (select 1 from public.payments p where p.tenant_id = b.id and p.period = b.period and p.status = 'menunggu') as menunggu
    from b where b.end_date is null or b.due < b.end_date
  ) select h.period, h.due, h.sisa, h.menunggu from h where h.sisa > 0 order by h.period
$$;

-- Penghuni melihat tagihannya sendiri.
create function public.info_penghuni(p_room uuid, p_name text, p_code text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare k jsonb := public.cek_kode(p_room, p_name, p_code); t uuid;
begin
  if k ? 'error' then return k; end if;
  t := (k->>'id')::uuid;
  return (select jsonb_build_object('name', x.name, 'unit', u.name, 'room', r.no,
    'bank', (select bank from public.pay_info), 'warn_days', (select warn_days from public.settings),
    'bills', coalesce((select jsonb_agg(jsonb_build_object('period', g.period, 'due', g.due, 'left', g.sisa, 'waiting', g.menunggu) order by g.period) from public.tagihan(t) g), '[]'),
    'history', coalesce((select jsonb_agg(jsonb_build_object('period', p.period, 'amount', p.amount, 'paid_on', p.paid_on, 'status', p.status, 'reason', p.reason) order by p.period desc, p.created_at desc)
      from public.payments p where p.tenant_id = t), '[]'))
    from public.tenants x join public.rooms r on r.id = x.room_id join public.units u on u.id = r.unit_id where x.id = t);
end $$;

-- Izin unggah: berlaku 10 menit, hanya keluar bila kamar dan kode cocok.
create function public.minta_unggah(p_room uuid, p_name text, p_code text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare k jsonb := public.cek_kode(p_room, p_name, p_code); t uuid; i uuid; w int := (select warn_days from public.settings);
begin
  if k ? 'error' then return k; end if;
  t := (k->>'id')::uuid;
  if not exists (select 1 from public.tagihan(t) g where not g.menunggu) then
    return jsonb_build_object('error', 'Tidak ada tagihan yang perlu dibayar.'); end if;
  if exists (select 1 from public.tagihan(t) g where g.menunggu)
     and (select min(g.due) from public.tagihan(t) g where not g.menunggu) > public.today_wib() + w then
    return jsonb_build_object('error', 'Bukti Anda sebelumnya masih diperiksa pemilik.'); end if;
  delete from public.upload_tickets where created_at < now() - interval '1 day';
  if (select count(*) from public.upload_tickets where tenant_id = t) >= 10 then
    return jsonb_build_object('error', 'Terlalu banyak unggahan hari ini. Hubungi pemilik.'); end if;
  insert into public.upload_tickets (tenant_id) values (t) returning id into i;
  return jsonb_build_object('ticket', i);
end $$;

create function public.tiket_sah(p_ticket text) returns boolean language sql stable security definer set search_path = ''
as $$ select exists (select 1 from public.upload_tickets where id::text = p_ticket and created_at > now() - interval '10 minutes') $$;

-- Mencatat bukti untuk bulan tertua yang belum lunas. Status selalu menunggu verifikasi pemilik.
create function public.kirim_bukti(p_ticket uuid, p_sender text, p_proof text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare t uuid; g record; b numeric;
begin
  delete from public.upload_tickets where id = p_ticket and created_at > now() - interval '10 minutes' returning tenant_id into t;
  if t is null then return jsonb_build_object('error', 'Waktu unggah habis. Kirim ulang.'); end if;
  if p_proof is null or p_proof not like p_ticket::text || '/%' then raise exception 'Berkas bukti tidak sesuai.'; end if;
  perform 1 from public.tenants where id = t for update;
  select * into g from public.tagihan(t) x where not x.menunggu order by x.period limit 1;
  if g.period is null then return jsonb_build_object('error', 'Tidak ada tagihan yang perlu dibayar.'); end if;
  select coalesce((select p.bill from public.payments p where p.tenant_id = t and p.period = g.period and p.status = 'lunas' order by p.created_at desc limit 1), x.rent) into b from public.tenants x where x.id = t;
  insert into public.payments (tenant_id, period, bill, amount, paid_on, proof_path, sender)
  values (t, g.period, b, g.sisa, public.today_wib(), p_proof, left(coalesce(p_sender, ''), 80));
  return jsonb_build_object('period', g.period);
end $$;

-- ---------- aturan akses ----------
alter table public.owners enable row level security;
alter table public.guards enable row level security;
alter table public.settings enable row level security;
alter table public.pay_info enable row level security;
alter table public.units enable row level security;
alter table public.room_types enable row level security;
alter table public.rooms enable row level security;
alter table public.photos enable row level security;
alter table public.tenants enable row level security;
alter table public.payments enable row level security;
alter table public.tenant_codes enable row level security;
alter table public.upload_tickets enable row level security;
alter table public.code_attempts enable row level security;

revoke all on all tables in schema public from anon, authenticated;
grant usage on schema public to anon, authenticated;
grant select on public.settings, public.units, public.room_types, public.rooms, public.photos to anon, authenticated;
grant insert, update, delete on public.units, public.room_types, public.rooms, public.photos to authenticated;
grant update on public.settings, public.pay_info to authenticated;
grant select on public.pay_info to authenticated;
grant select, insert, update, delete on public.tenants, public.payments to authenticated;
grant select on public.tenant_codes to authenticated;
grant select, delete on public.guards to authenticated;

create policy baca on public.settings for select using (true);
create policy baca on public.units for select using (true);
create policy baca on public.room_types for select using (true);
create policy baca on public.rooms for select using (true);
create policy baca on public.photos for select using (true);
create policy ubah on public.settings for update to authenticated using ((select public.is_owner())) with check ((select public.is_owner()));
create policy kelola on public.units for all to authenticated using ((select public.is_owner())) with check ((select public.is_owner()));
create policy kelola on public.room_types for all to authenticated using ((select public.is_owner())) with check ((select public.is_owner()));
create policy kelola on public.rooms for all to authenticated using ((select public.is_owner())) with check ((select public.is_owner()));
create policy kelola on public.photos for all to authenticated using ((select public.is_owner())) with check ((select public.is_owner()));
create policy kelola on public.tenants for all to authenticated using ((select public.is_owner())) with check ((select public.is_owner()));
create policy kelola on public.payments for all to authenticated using ((select public.is_owner())) with check ((select public.is_owner()));
create policy kelola on public.pay_info for all to authenticated using ((select public.is_owner())) with check ((select public.is_owner()));
create policy kelola on public.guards for all to authenticated using ((select public.is_owner())) with check ((select public.is_owner()));
create policy baca on public.tenant_codes for select to authenticated using ((select public.is_owner()));

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.room_status(), public.is_owner(), public.today_wib(), public.tiket_sah(text),
  public.info_penghuni(uuid, text, text), public.minta_unggah(uuid, text, text), public.kirim_bukti(uuid, text, text) to anon, authenticated;
grant execute on function public.peran(), public.kamar_kerja(), public.tandai_bersih(uuid),
  public.simpan_penjaga(text, text, text, uuid), public.ganti_kode(uuid), public.cek_kamar() to authenticated;

-- ---------- penyimpanan foto ----------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('foto', 'foto', true, 5242880, array['image/jpeg']),
  ('bukti', 'bukti', false, 5242880, array['image/jpeg','application/pdf'])
on conflict (id) do nothing;
create policy foto_kelola on storage.objects for all to authenticated
  using (bucket_id = 'foto' and (select public.is_owner())) with check (bucket_id = 'foto' and (select public.is_owner()));
create policy bukti_kirim on storage.objects for insert to anon, authenticated
  with check (bucket_id = 'bukti' and public.tiket_sah((storage.foldername(name))[1]));
create policy bukti_baca on storage.objects for select to authenticated
  using (bucket_id = 'bukti' and (select public.is_owner()));
create policy bukti_hapus on storage.objects for delete to authenticated
  using (bucket_id = 'bukti' and (select public.is_owner()));

-- ---------- keuangan (hanya pemilik) ----------
create table public.staff (
  id uuid primary key default gen_random_uuid(), name text not null, job text not null default '',
  salary numeric not null default 0 check (salary >= 0),
  unit_id uuid references public.units(id) on delete set null, active boolean not null default true
);
create table public.cash (
  id uuid primary key default gen_random_uuid(), kind text not null check (kind in ('masuk','keluar')),
  date date not null, category text not null, amount numeric not null check (amount > 0),
  unit_id uuid references public.units(id) on delete set null,
  staff_id uuid references public.staff(id) on delete set null,
  salary_month text check (salary_month ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  note text not null default '', proof_path text, created_at timestamptz not null default now()
);
create index on public.cash (date);
alter table public.staff enable row level security;
alter table public.cash enable row level security;
revoke all on public.staff, public.cash from anon, authenticated;
grant select, insert, update, delete on public.staff, public.cash to authenticated;
create policy kelola on public.staff for all to authenticated using ((select public.is_owner())) with check ((select public.is_owner()));
create policy kelola on public.cash for all to authenticated using ((select public.is_owner())) with check ((select public.is_owner()));
create policy nota_kirim on storage.objects for insert to authenticated
  with check (bucket_id = 'bukti' and (storage.foldername(name))[1] = 'nota' and (select public.is_owner()));

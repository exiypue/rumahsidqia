-- Tambahan: admin per rumah kos, rekening per kos, dan kontak WhatsApp per kos.
-- Jalankan SETELAH database.sql. Aman dijalankan ulang, data yang ada tidak berubah.
alter table public.units add column if not exists wa text not null default '';

create table if not exists public.unit_pay (
  unit_id uuid primary key references public.units(id) on delete cascade, bank text not null default ''
);
create table if not exists public.unit_admins (
  user_id uuid not null references auth.users(id) on delete cascade,
  unit_id uuid not null references public.units(id) on delete cascade,
  email text not null, name text not null, primary key (user_id, unit_id)
);
alter table public.unit_pay enable row level security;
alter table public.unit_admins enable row level security;
revoke all on public.unit_pay, public.unit_admins from anon, authenticated;
grant select, insert, update, delete on public.unit_pay to authenticated;
grant select, delete on public.unit_admins to authenticated;

-- ---------- siapa boleh mengelola apa ----------
create or replace function public.kelola_unit(p_unit uuid) returns boolean language sql stable security definer set search_path = ''
as $$ select public.is_owner() or exists (select 1 from public.unit_admins where user_id = auth.uid() and unit_id = p_unit) $$;

create or replace function public.kelola_kamar(p_room uuid) returns boolean language sql stable security definer set search_path = ''
as $$ select public.is_owner() or exists (select 1 from public.rooms r join public.unit_admins a on a.unit_id = r.unit_id where r.id = p_room and a.user_id = auth.uid()) $$;

create or replace function public.kelola_penghuni(p_tenant uuid) returns boolean language sql stable security definer set search_path = ''
as $$ select public.is_owner() or exists (select 1 from public.tenants t join public.rooms r on r.id = t.room_id
  join public.unit_admins a on a.unit_id = r.unit_id where t.id = p_tenant and a.user_id = auth.uid()) $$;

create or replace function public.kelola_folder(p_folder text) returns boolean language sql stable security definer set search_path = ''
as $$ select exists (select 1 from public.unit_admins where user_id = auth.uid() and unit_id::text = p_folder) $$;

create or replace function public.adalah_admin() returns boolean language sql stable security definer set search_path = ''
as $$ select exists (select 1 from public.unit_admins where user_id = auth.uid()) $$;

create or replace function public.boleh_bukti(p_name text) returns boolean language sql stable security definer set search_path = ''
as $$ select exists (select 1 from public.payments p where p.proof_path = p_name and public.kelola_penghuni(p.tenant_id))
  or exists (select 1 from public.cash c where c.proof_path = p_name and c.unit_id is not null and public.kelola_unit(c.unit_id)) $$;

create or replace function public.jaga_unit(p_unit uuid) returns boolean language sql stable security definer set search_path = ''
as $$ select public.kelola_unit(p_unit) or exists (select 1 from public.guards where user_id = auth.uid() and (unit_id is null or unit_id = p_unit)) $$;

create or replace function public.peran() returns text language sql stable security definer set search_path = ''
as $$ select case when public.is_owner() then 'pemilik' when public.adalah_admin() then 'admin'
  when exists (select 1 from public.guards where user_id = auth.uid()) then 'penjaga' else 'umum' end $$;

create or replace function public.ganti_kode(p_tenant uuid) returns text language plpgsql security definer set search_path = '' as $$
declare r uuid; c text;
begin
  if not public.kelola_penghuni(p_tenant) then raise exception 'Akun ini tidak punya akses ke penghuni itu.'; end if;
  select room_id into r from public.tenants where id = p_tenant;
  c := public.kode_acak(r);
  update public.tenant_codes set code = c where tenant_id = p_tenant;
  delete from public.code_attempts where room_id = r;
  return c;
end $$;

-- Hanya pemilik yang menunjuk admin. Akunnya dibuat dulu di Supabase, Authentication, Users.
create or replace function public.simpan_admin(p_email text, p_name text, p_units uuid[]) returns void
language plpgsql security definer set search_path = '' as $$
declare u uuid;
begin
  if not public.is_owner() then raise exception 'Hanya pemilik yang bisa menunjuk admin.'; end if;
  if coalesce(array_length(p_units, 1), 0) = 0 then raise exception 'Pilih minimal satu rumah kos.'; end if;
  select id into u from auth.users where lower(email) = lower(trim(p_email));
  if u is null then raise exception 'Akun dengan email itu belum ada. Buat dulu di Supabase, menu Authentication, Users.'; end if;
  if exists (select 1 from public.owners where user_id = u) then raise exception 'Email itu milik akun pemilik.'; end if;
  delete from public.unit_admins where user_id = u;
  insert into public.unit_admins select u, x, lower(trim(p_email)), p_name from unnest(p_units) x group by x;
end $$;

-- Penghuni melihat rekening kosnya sendiri. Kos yang punya admin tetapi rekeningnya kosong
-- tidak menampilkan rekening utama, supaya uang tidak salah kirim.
create or replace function public.info_penghuni(p_room uuid, p_name text, p_code text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare k jsonb := public.cek_kode(p_room, p_name, p_code); t uuid;
begin
  if k ? 'error' then return k; end if;
  t := (k->>'id')::uuid;
  return (select jsonb_build_object('name', x.name, 'unit', u.name, 'room', r.no,
    'bank', case when coalesce(up.bank, '') <> '' then up.bank
                 when exists (select 1 from public.unit_admins a where a.unit_id = u.id) then ''
                 else (select bank from public.pay_info) end,
    'wa', coalesce(nullif(u.wa, ''), (select wa from public.settings)),
    'warn_days', (select warn_days from public.settings),
    'bills', coalesce((select jsonb_agg(jsonb_build_object('period', g.period, 'due', g.due, 'left', g.sisa, 'waiting', g.menunggu) order by g.period) from public.tagihan(t) g), '[]'),
    'history', coalesce((select jsonb_agg(jsonb_build_object('period', p.period, 'amount', p.amount, 'paid_on', p.paid_on, 'status', p.status, 'reason', p.reason) order by p.period desc, p.created_at desc)
      from public.payments p where p.tenant_id = t), '[]'))
    from public.tenants x join public.rooms r on r.id = x.room_id join public.units u on u.id = r.unit_id
    left join public.unit_pay up on up.unit_id = u.id where x.id = t);
end $$;

revoke execute on function public.kelola_unit(uuid), public.kelola_kamar(uuid), public.kelola_penghuni(uuid), public.kelola_folder(text),
  public.adalah_admin(), public.boleh_bukti(text), public.simpan_admin(text, text, uuid[]) from public, anon, authenticated;
grant execute on function public.kelola_unit(uuid), public.kelola_kamar(uuid), public.kelola_penghuni(uuid), public.kelola_folder(text),
  public.adalah_admin(), public.boleh_bukti(text), public.simpan_admin(text, text, uuid[]) to authenticated;

-- ---------- aturan akses admin ----------
drop policy if exists admin_ubah on public.units;
create policy admin_ubah on public.units for update to authenticated using (public.kelola_unit(id)) with check (public.kelola_unit(id));
drop policy if exists admin_kelola on public.rooms;
create policy admin_kelola on public.rooms for all to authenticated using (public.kelola_unit(unit_id)) with check (public.kelola_unit(unit_id));
drop policy if exists admin_kelola on public.room_types;
create policy admin_kelola on public.room_types for all to authenticated using (public.kelola_unit(unit_id)) with check (public.kelola_unit(unit_id));
drop policy if exists admin_kelola on public.photos;
create policy admin_kelola on public.photos for all to authenticated using (public.kelola_unit(unit_id)) with check (public.kelola_unit(unit_id));
drop policy if exists admin_kelola on public.tenants;
create policy admin_kelola on public.tenants for all to authenticated using (public.kelola_kamar(room_id)) with check (public.kelola_kamar(room_id));
drop policy if exists admin_kelola on public.payments;
create policy admin_kelola on public.payments for all to authenticated using (public.kelola_penghuni(tenant_id)) with check (public.kelola_penghuni(tenant_id));
drop policy if exists admin_baca on public.tenant_codes;
create policy admin_baca on public.tenant_codes for select to authenticated using (public.kelola_penghuni(tenant_id));
drop policy if exists admin_kelola on public.cash;
create policy admin_kelola on public.cash for all to authenticated
  using (unit_id is not null and public.kelola_unit(unit_id)) with check (unit_id is not null and public.kelola_unit(unit_id));
drop policy if exists admin_kelola on public.staff;
create policy admin_kelola on public.staff for all to authenticated
  using (unit_id is not null and public.kelola_unit(unit_id)) with check (unit_id is not null and public.kelola_unit(unit_id));
drop policy if exists admin_baca on public.guards;
create policy admin_baca on public.guards for select to authenticated using (unit_id is not null and public.kelola_unit(unit_id));
drop policy if exists kelola on public.unit_pay;
create policy kelola on public.unit_pay for all to authenticated using (public.kelola_unit(unit_id)) with check (public.kelola_unit(unit_id));
drop policy if exists kelola on public.unit_admins;
create policy kelola on public.unit_admins for all to authenticated using ((select public.is_owner())) with check ((select public.is_owner()));
drop policy if exists baca_sendiri on public.unit_admins;
create policy baca_sendiri on public.unit_admins for select to authenticated using (user_id = (select auth.uid()));

drop policy if exists admin_foto on storage.objects;
create policy admin_foto on storage.objects for all to authenticated
  using (bucket_id = 'foto' and public.kelola_folder((storage.foldername(name))[1]))
  with check (bucket_id = 'foto' and public.kelola_folder((storage.foldername(name))[1]));
drop policy if exists admin_nota on storage.objects;
create policy admin_nota on storage.objects for insert to authenticated
  with check (bucket_id = 'bukti' and (storage.foldername(name))[1] = 'nota' and public.adalah_admin());
drop policy if exists admin_bukti on storage.objects;
create policy admin_bukti on storage.objects for select to authenticated using (bucket_id = 'bukti' and public.boleh_bukti(name));
drop policy if exists admin_bukti_hapus on storage.objects;
create policy admin_bukti_hapus on storage.objects for delete to authenticated using (bucket_id = 'bukti' and public.boleh_bukti(name));

select 'BERHASIL' as hasil;

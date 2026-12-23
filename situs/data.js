// Lapisan data. Dua versi dengan fungsi yang sama: Supabase (asli) dan contoh (di memori).
window.KosData = (() => {
const p2 = n => String(n).padStart(2, '0');
const iso = d => d.getFullYear() + '-' + p2(d.getMonth() + 1) + '-' + p2(d.getDate());
const priced = (r, T) => ({ ...r, own_price: r.price, price: +(r.price ?? T.find(t => t.id === r.type_id)?.price ?? 0) });
const EMPTY = () => ({ role: 'umum', user: null, settings: { brand: '', wa: '', warn_days: 7 }, bank: '', units: [], types: [], rooms: [], photos: [], tenants: [], payments: [], codes: {}, cash: [], staff: [], kerja: [], guards: [], admins: [], ubank: {}, siap: true });

/* ---------- Supabase ---------- */
async function supa({ url, key }) {
  await new Promise((ok, no) => { const s = document.createElement('script'); s.src = 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.120.0/dist/umd/supabase.js'; s.onload = ok; s.onerror = () => no(Error('Pustaka Supabase gagal dimuat.')); document.head.append(s) });
  const sb = window.supabase.createClient(url, key);
  const go = async q => { const { data, error } = await q; if (error) throw error; return data };
  const all = async (t, key = 'id') => { let o = []; for (let i = 0; ; i += 1000) { const d = await go(sb.from(t).select('*').order(key).range(i, i + 999)); o = o.concat(d); if (d.length < 1000) return o } };
  const up = async (bucket, dir, blob) => { const path = dir + '/' + crypto.randomUUID() + (blob.type === 'application/pdf' ? '.pdf' : '.jpg'); await go(sb.storage.from(bucket).upload(path, blob, { contentType: blob.type })); return path };
  const drop = (bucket, paths) => paths.length ? sb.storage.from(bucket).remove(paths) : null;
  const ask = async q => { const d = await go(q); if (d?.error) throw Error(d.error); return d };
  return {
    demo: false,
    async load() {
      const o = EMPTY(), ses = (await sb.auth.getSession()).data.session;
      o.user = ses?.user.email || null;
      if (ses) o.role = await go(sb.rpc('peran'));
      const [st, units, types, rooms, photos, rs] = await Promise.all([go(sb.from('settings').select('*').single()), all('units'), all('room_types'), all('rooms'), all('photos'), go(sb.rpc('room_status'))]);
      const m = new Map(rs.map(x => [x.room_id, x]));
      Object.assign(o, { settings: st, units, types, rooms: rooms.map(r => ({ ...priced(r, types), status: m.get(r.id)?.status || 'kosong', free_from: m.get(r.id)?.free_from })), photos: photos.sort((a, b) => a.created_at.localeCompare(b.created_at)).map(p => ({ ...p, url: sb.storage.from('foto').getPublicUrl(p.path).data.publicUrl })) });
      if (o.role !== 'umum') o.kerja = await go(sb.rpc('kamar_kerja'));
      if (o.role === 'pemilik' || o.role === 'admin') {
        try { const [a, b] = await Promise.all([all('unit_admins', 'unit_id'), all('unit_pay', 'unit_id')]); o.admins = a; o.ubank = Object.fromEntries(b.map(x => [x.unit_id, x.bank])) } catch (e) { if (!/PGRST205|42P01/.test(e.code)) throw e; o.siap = false }
        o.guards = await all('guards', 'user_id'); const [t, p, k, b] = await Promise.all([all('tenants'), all('payments'), all('tenant_codes', 'tenant_id'), go(sb.from('pay_info').select('bank').maybeSingle())]); Object.assign(o, { tenants: t, payments: p.sort((a, b) => a.created_at.localeCompare(b.created_at)), bank: b?.bank || '', codes: Object.fromEntries(k.map(x => [x.tenant_id, x.code])) });
        try { const [c, s] = await Promise.all([all('cash'), all('staff')]); Object.assign(o, { cash: c, staff: s }) } catch (e) { if (!/PGRST205|42P01/.test(e.code)) throw e; o.cash = null } }
      return o;
    },
    async save(t, id, row) { return go(id ? sb.from(t).update(row).eq('id', id).select('id').single() : sb.from(t).insert(row).select('id').single()) },
    async saveMany(t, rows) { return go(sb.from(t).insert(rows)) },
    async del(t, id) {
      let ph = [], pr = [];
      const pk = { units: 'unit_id', rooms: 'room_id', room_types: 'type_id' }[t]; if (pk) ph = await go(sb.from('photos').select('path').eq(pk, id));
      if (t === 'photos') ph = await go(sb.from('photos').select('path').eq('id', id));
      if (t === 'tenants') pr = await go(sb.from('payments').select('proof_path').eq('tenant_id', id));
      if (t === 'payments') pr = await go(sb.from('payments').select('proof_path').eq('id', id));
      if (t === 'cash') pr = await go(sb.from('cash').select('proof_path').eq('id', id));
      await drop('bukti', pr.map(x => x.proof_path).filter(Boolean));
      await go(sb.from(t).delete().eq('id', id).select('id').single());
      await drop('foto', ph.map(x => x.path));
    },
    async settings(s, bank) { await go(sb.from('settings').update(s).eq('id', 1).select('id').single()); await go(sb.from('pay_info').update({ bank }).eq('id', 1).select('id').single()) },
    async addPhoto(blob, unit_id, room_id, type_id) { const path = await up('foto', unit_id, blob); await go(sb.from('photos').insert({ unit_id, room_id: room_id || null, type_id: type_id || null, path })) },
    info(room, code, name) { return ask(sb.rpc('info_penghuni', { p_room: room, p_name: name, p_code: code })) },
    async send(room, code, name, blob) { const { ticket } = await ask(sb.rpc('minta_unggah', { p_room: room, p_name: name, p_code: code })), p = await up('bukti', ticket, blob); return ask(sb.rpc('kirim_bukti', { p_ticket: ticket, p_sender: name, p_proof: p })) },
    async clean(room) { await go(sb.rpc('tandai_bersih', { p_room: room })) },
    async saveGuard(g) { await go(sb.rpc('simpan_penjaga', { p_email: g.email, p_name: g.name, p_phone: g.phone, p_unit: g.unit_id || null })) },
    async delGuard(id) { await go(sb.from('guards').delete().eq('user_id', id).select('user_id').single()) },
    async unitBank(u, bank) { await go(sb.from('unit_pay').upsert({ unit_id: u, bank })) },
    async saveAdmin(g) { await go(sb.rpc('simpan_admin', { p_email: g.email, p_name: g.name, p_units: g.units })) },
    async delAdmin(id) { await go(sb.from('unit_admins').delete().eq('user_id', id)) },
    async receipt(blob) { return up('bukti', 'nota', blob) },
    async cover(id) { const [f] = await go(sb.from('photos').select('created_at').order('created_at').limit(1)); await go(sb.from('photos').update({ created_at: new Date(new Date(f.created_at) - 1000).toISOString() }).eq('id', id).select('id').single()) },
    async proofUrl(path) { return (await go(sb.storage.from('bukti').createSignedUrl(path, 600))).signedUrl },
    async newCode(t) { return go(sb.rpc('ganti_kode', { p_tenant: t })) },
    async signIn(email, password) { await go(sb.auth.signInWithPassword({ email, password })) },
    async signOut() { await sb.auth.signOut() }
  };
}

/* ---------- mode contoh ---------- */
function contoh(saved) {
  const now = new Date(), today = iso(now), id = () => 'x' + Math.random().toString(36).slice(2, 10);
  const shift = (days, months) => { const d = new Date(now.getFullYear(), now.getMonth(), now.getDate() + days), t = new Date(d.getFullYear(), d.getMonth() + months, 1), last = new Date(t.getFullYear(), t.getMonth() + 1, 0).getDate(); t.setDate(Math.min(d.getDate(), last)); return iso(t) };
  const foto = (a, b, kind) => 'data:image/svg+xml,' + encodeURIComponent(kind ? `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 480 300"><path fill="${a}" d="M0 0h480v300H0z"/><path fill="#0002" d="M0 225h480v75H0z"/><path fill="#cfeaf2" d="M52 42h130v104H52z"/><path fill="#fff" d="M113 42h7v104h-7zM52 91h130v6H52z"/><path fill="${b}" d="M40 34h34v124H40zM162 34h34v124h-34z"/><path fill="#7a4a2c" d="M214 140h14v112h-14zM222 206h226v40H222z"/><path fill="#fff" d="M226 176h222v34H226z"/><path fill="${b}" d="M292 172h156v46H292z"/><rect x="234" y="158" width="52" height="26" rx="9" fill="#ffcb3d"/><path fill="#7a4a2c" d="M352 60h84v8h-84z"/><path fill="#b23f27" d="M360 28h12v32h-12z"/><path fill="#0f625d" d="M374 34h10v26h-10z"/><path fill="#ffcb3d" d="M387 25h13v35h-13z"/></svg>` : `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 480 300"><path fill="#bfe4ea" d="M0 0h480v300H0z"/><circle cx="404" cy="58" r="26" fill="#ffcb3d"/><path fill="#6f8f8a" d="M0 244h480v56H0z"/><path fill="#b23f27" d="M92 62h296l44 60H48z"/><path fill="${a}" d="M66 122h348v136H66z"/><path fill="#0002" d="M66 122h348v12H66z"/>${[0, 1, 2, 3].map(i => `<path fill="${i === 2 ? '#ffcb3d' : b}" d="M${92 + i * 80} 158h50v100h-50z"/>`).join('')}</svg>`);
  let D = saved;
  if (!D) {
    D = EMPTY(); D.role = 'umum'; D.settings.brand = 'Rumah kos (contoh)'; D.bank = 'Nomor rekening pemilik tampil di sini,\nsetelah kode penghuni cocok.';
    const nm = ['Rani', 'Dimas', 'Sari', 'Bagus', 'Laila', 'Yoga', 'Putri', 'Fajar', 'Nadia', 'Arif', 'Wulan', 'Hendra']; let n = 0;
    [['Kos Melati', 'Putri', 6, [['Tipe A', 850000, 'Kipas angin, kamar mandi luar', 4], ['Tipe B', 1100000, 'AC, kamar mandi dalam', 6]], 'WiFi, dapur bersama, parkir motor', '#ffd9c7', '#b0574b'], ['Kos Kenanga', 'Putra', 5, [['Standar', 700000, 'Kasur, lemari, meja', 5]], 'WiFi, parkir motor, jemuran', '#fff1d0', '#0f625d'], ['Kos Flamboyan', 'Campur', 5, [['Standar', 1200000, 'AC, kamar mandi dalam', 3], ['Deluxe', 1600000, 'AC, kamar mandi dalam, air panas, kulkas', 5]], 'WiFi, parkir mobil, laundry', '#d9efe9', '#31577a']].forEach(([name, type, c, tp, facilities, a, b], i) => {
      const u = 'u' + i; D.units.push({ id: u, name, type, facilities, address: 'Alamat contoh', maps_url: '', descr: '' });
      D.photos.push({ id: 'f' + i, unit_id: u, room_id: null, url: foto(a, b, 0) }, { id: 'g' + i, unit_id: u, room_id: null, url: foto(a, b, 1) });
      tp.forEach(([name, price, facilities], x) => D.types.push({ id: u + 't' + x, unit_id: u, name, price, facilities }));
      for (let j = 1; j <= c; j++) {
        const r = u + 'r' + j, x = tp.findIndex(y => j <= y[3]), price = tp[x][1]; D.rooms.push({ id: r, unit_id: u, no: String(j), type_id: u + 't' + x, price: null, note: '', repair: i === 1 && j === 5 });
        if (j === 3) { D.photos.push({ id: 'k' + i, unit_id: u, room_id: r, url: foto(b === '#0f625d' ? '#fdf3dc' : a, b, 1) }); continue } if (i === 1 && j === 5 || n > 11) continue;
        const t = 't' + n, off = [3, -5, 14, 6, 20, -2, 11, 25, 9, 17, 2, 28][n], start = shift(off, -4), from = shift(off, -3).slice(0, 7), last = shift(off, 0).slice(0, 7);
        D.tenants.push({ id: t, room_id: r, name: nm[n], phone: '', start_date: start, end_date: n === 4 ? shift(5, 0) : null, rent: price, deposit: 0, bill_from: from }); D.codes[t] = String(101 + n);
        [-3, -2, -1].forEach(k => D.payments.push({ id: t + 'p' + k, tenant_id: t, period: shift(off, k).slice(0, 7), bill: price, amount: price, paid_on: shift(off - 1, k), method: 'Transfer', note: '', status: 'lunas', reason: '', proof_path: null }));
        if (n === 5) D.payments.push({ id: 'tunggu', tenant_id: t, period: last, bill: price, amount: price, paid_on: today, method: 'Transfer', note: '', status: 'menunggu', reason: '', proof_path: null }); n++;
      }
    });
  }
  if (!saved) {
    D.tenants.push({ id: 'lama', room_id: 'u0r3', name: 'Tika', phone: '', start_date: shift(-2, -2), end_date: shift(-2, 0), rent: 850000, deposit: 0, bill_from: shift(-2, -1).slice(0, 7) }); D.codes.lama = '199';
    D.payments.push({ id: 'lamap', tenant_id: 'lama', period: shift(-2, -1).slice(0, 7), bill: 850000, amount: 850000, paid_on: shift(-2, -1), method: 'Transfer', note: '', status: 'lunas', reason: '', proof_path: null });
    D.admins.push({ user_id: 'a0', unit_id: 'u1', email: 'admin@contoh.id', name: 'Bu Dewi' }); D.ubank.u1 = 'Rekening khusus Kos Kenanga tampil di sini.';
    D.guards.push({ user_id: 'g0', email: 'penjaga@contoh.id', name: 'Pak Slamet', phone: '', unit_id: null });
    D.staff.push({ id: 's0', name: 'Pak Slamet', job: 'Penjaga', salary: 1500000, unit_id: null, active: true }, { id: 's1', name: 'Bu Yati', job: 'Kebersihan', salary: 900000, unit_id: null, active: true });
    [-3, -2, -1, 0].forEach(k => { const f = shift(0, k).slice(0, 8), d = n => { const x = f + p2(n); return x > today ? today : x }, add = (kind, date, category, amount, unit_id, note, staff_id) => D.cash.push({ id: 'c' + D.cash.length, kind, date, category, amount, unit_id, note, staff_id: staff_id || null, salary_month: staff_id ? f.slice(0, 7) : null, proof_path: null });
      add('keluar', d(1), 'Gaji pegawai', 1500000, null, 'Pak Slamet', 's0'); if (k) add('keluar', d(1), 'Gaji pegawai', 900000, null, 'Bu Yati', 's1'); add('keluar', d(3), 'Listrik', 620000 + k * 35000, 'u0', 'Token dan tagihan'); add('keluar', d(4), 'Internet', 375000, null, ''); add('keluar', d(6), 'Belanja', 180000 - k * 22000, 'u2', 'Sabun, lampu'); if (k === -1) add('keluar', d(12), 'Perbaikan', 850000, 'u1', 'Atap bocor'); add('masuk', d(8), 'Parkir', 150000, 'u2', '') });
  }
  const read = b => new Promise((ok, no) => { const r = new FileReader(); r.onload = () => ok(r.result); r.onerror = no; r.readAsDataURL(b) });
  const stat = r => { const t = D.tenants.filter(t => t.room_id === r.id && (!t.end_date || t.end_date > today)).sort((a, b) => (b.end_date || '9999').localeCompare(a.end_date || '9999'))[0]; return t ? t.end_date ? ['akan', t.end_date] : ['isi'] : r.repair ? ['rusak'] : ['kosong'] };
  const kerja = r => {
    const T = D.tenants.filter(t => t.room_id === r.id), c = T.filter(t => t.start_date <= today && (!t.end_date || t.end_date > today)).sort((a, b) => b.start_date.localeCompare(a.start_date))[0], v = T.map(t => t.end_date).filter(d => d && d <= today).sort().pop() || null, n = T.map(t => t.start_date).filter(d => d > today).sort()[0] || null;
    return { room_id: r.id, occupant: c?.name || null, end_date: c?.end_date || null, vacated: v, dirty: !!v && (!r.cleaned_on || r.cleaned_on < v) && (!c || c.start_date === today), next_start: n };
  };
  const clash = (id, x) => { const t = D.tenants.find(t => t.id !== id && t.room_id === x.room_id && t.start_date < (x.end_date || '9999') && x.start_date < (t.end_date || '9999')); if (t) throw Error('Kamar itu masih ditempati penghuni lain pada tanggal tersebut.') };
  return {
    demo: true, raw: () => D,
    setRole(r) { D.role = r === 'penghuni' ? 'umum' : r; D.user = D.role === 'umum' ? null : r },
    async load() {
      const own = D.role === 'pemilik', adm = D.role === 'admin', mine = adm ? ['u1'] : [], ro = new Set(D.rooms.filter(r => mine.includes(r.unit_id)).map(r => r.id)), tn = D.tenants.filter(t => ro.has(t.room_id)), ti = new Set(tn.map(t => t.id));
      return structuredClone({ ...D, ...(own ? {} : adm ? { bank: '', tenants: tn, payments: D.payments.filter(p => ti.has(p.tenant_id)), codes: Object.fromEntries(Object.entries(D.codes).filter(x => ti.has(x[0]))), cash: D.cash.filter(c => mine.includes(c.unit_id)), staff: D.staff.filter(c => mine.includes(c.unit_id)), guards: [], admins: D.admins.filter(a => mine.includes(a.unit_id)), ubank: { u1: D.ubank.u1 || '' } } : { bank: '', tenants: [], payments: [], codes: {}, cash: [], staff: [], guards: [], admins: [], ubank: {} }), kerja: D.role === 'umum' ? [] : D.rooms.filter(r => !adm || ro.has(r.id)).map(kerja), rooms: D.rooms.map(r => { const [status, free_from] = stat(r); return { ...priced(r, D.types), status, free_from } }) });
    },
    async save(t, i, row) { if (t === 'room_types') t = 'types'; if (t === 'tenants') clash(i, { ...D.tenants.find(x => x.id === i), ...row }); if (i) { Object.assign(D[t].find(x => x.id === i), row); return { id: i } } const n = { status: 'lunas', reason: '', ...row, id: id() }; D[t].push(n); if (t === 'tenants') D.codes[n.id] = String(Math.floor(Math.random() * 900 + 100)); return { id: n.id } },
    async saveMany(t, rows) { rows.forEach(r => D[t].push({ note: '', repair: false, ...r, id: id() })) },
    async del(t, i) {
      if (t === 'room_types') { if (D.rooms.some(r => r.type_id === i)) throw Error('Tipe ini masih dipakai kamar.'); D.photos = D.photos.filter(p => p.type_id !== i); D.types = D.types.filter(x => x.id !== i); return }
      if (t === 'units') D.types = D.types.filter(x => x.unit_id !== i);
      if (t !== 'photos' && t !== 'payments' && t !== 'tenants') { const rs = D.rooms.filter(r => t === 'units' ? r.unit_id === i : r.id === i).map(r => r.id); if (D.tenants.some(x => rs.includes(x.room_id))) throw Error('Masih ada penghuni.'); D.photos = D.photos.filter(p => p.unit_id !== i && p.room_id !== i); if (t === 'units') D.rooms = D.rooms.filter(r => r.unit_id !== i) }
      if (t === 'tenants') D.payments = D.payments.filter(p => p.tenant_id !== i); D[t] = D[t].filter(x => x.id !== i);
    },
    async settings(s, bank) { Object.assign(D.settings, s); D.bank = bank },
    async addPhoto(b, unit_id, room_id, type_id) { D.photos.push({ id: id(), unit_id, room_id: room_id || null, type_id: type_id || null, url: await read(b) }) },
    find(room, code, name) { const f = s => String(s || '').trim().split(' ')[0].toLowerCase(), t = D.tenants.find(t => t.room_id === room && f(t.name) === f(name) && D.codes[t.id] === String(code).replace(/\D/g, '')); if (!t) throw Error('Nama, kamar, dan kode tidak cocok. Periksa lagi, atau tanya pemilik.'); return t },
    async info(room, code, name) {
      const t = this.find(room, code, name), r = D.rooms.find(r => r.id === room), bills = [], [y, m] = (t.bill_from > t.start_date.slice(0, 7) ? t.bill_from : t.start_date.slice(0, 7)).split('-').map(Number);
      for (let i = 0; i < 200; i++) { const d = new Date(y, m - 1 + i, 1); if (d > new Date(now.getFullYear(), now.getMonth() + 12, 1)) break; const period = iso(d).slice(0, 7), due = period + '-' + p2(Math.min(+t.start_date.slice(8), new Date(d.getFullYear(), d.getMonth() + 1, 0).getDate())), l = D.payments.filter(p => p.tenant_id === t.id && p.period === period), left = t.rent - l.filter(p => p.status === 'lunas').reduce((a, p) => a + +p.amount, 0); if (left > 0 && (!t.end_date || due < t.end_date)) bills.push({ period, due, left, waiting: l.some(p => p.status === 'menunggu') }) }
      return { name: t.name, unit: D.units.find(u => u.id === r.unit_id).name, room: r.no, bank: D.ubank[r.unit_id] || (D.admins.some(a => a.unit_id === r.unit_id) ? '' : D.bank), wa: D.units.find(u => u.id === r.unit_id).wa || D.settings.wa, warn_days: D.settings.warn_days, bills, history: D.payments.filter(p => p.tenant_id === t.id).sort((a, b) => b.period.localeCompare(a.period)) };
    },
    async send(room, code, name, b) {
      const t = this.find(room, code, name), { bills, warn_days } = await this.info(room, code, name), x = bills.find(b => !b.waiting); if (!x) throw Error('Tidak ada tagihan yang perlu dibayar.');
      if (bills.some(b => b.waiting) && x.due > shift(warn_days, 0)) throw Error('Bukti Anda sebelumnya masih diperiksa pemilik.');
      D.payments.push({ id: id(), tenant_id: t.id, period: x.period, bill: t.rent, amount: x.left, paid_on: today, method: 'Transfer', note: '', status: 'menunggu', reason: '', sender: name, proof_path: await read(b) }); return { period: x.period };
    },
    async clean(room) { D.rooms.find(r => r.id === room).cleaned_on = today },
    async saveGuard(g) { D.guards = D.guards.filter(x => x.email !== g.email); D.guards.push({ ...g, user_id: id() }) },
    async delGuard(i) { D.guards = D.guards.filter(g => g.user_id !== i) },
    async unitBank(u, b) { D.ubank[u] = b },
    async saveAdmin(g) { const i = D.admins.find(a => a.email === g.email)?.user_id || id(); D.admins = D.admins.filter(a => a.email !== g.email).concat(g.units.map(u => ({ user_id: i, unit_id: u, email: g.email, name: g.name }))) },
    async delAdmin(i) { D.admins = D.admins.filter(a => a.user_id !== i) },
    async receipt(b) { return read(b) },
    async cover(i) { D.photos.sort((a, b) => (b.id === i) - (a.id === i)) },
    async proofUrl(p) { return p }, async newCode(t) { return D.codes[t] = String(Math.floor(Math.random() * 900 + 100)) }, async signIn() { }, async signOut() { this.setRole('umum') }
  };
}
return { open: (cfg, saved) => cfg.url && cfg.key ? supa(cfg) : Promise.resolve(contoh(saved)) };
})();

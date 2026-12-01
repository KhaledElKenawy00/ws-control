import { createClient } from 'npm:@supabase/supabase-js@2'

const SUPABASE_URL = Deno.env.get('SUPABASE_URL') || Deno.env.get('SB_URL') || 'http://127.0.0.1:54421'
const SERVICE_ROLE = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') || Deno.env.get('SB_SERVICE_ROLE_KEY') || ''
const JWT_SECRET = Deno.env.get('JWT_SECRET') ?? 'super-secret-jwt-token-with-at-least-32-characters-long'
const ADMIN_EMAIL = Deno.env.get('ADMIN_EMAIL') ?? 'admin@whatsappmanager.local'
const ADMIN_USERNAME = Deno.env.get('ADMIN_USERNAME') ?? 'admin'

const supabase = createClient(SUPABASE_URL, SERVICE_ROLE, { auth: { persistSession: false } })

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'GET,POST,PUT,DELETE,OPTIONS',
}

function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), { status, headers: { 'Content-Type': 'application/json', ...cors } })
}

function b64url(buf: ArrayBuffer | Uint8Array) {
  const bytes = buf instanceof Uint8Array ? buf : new Uint8Array(buf)
  let s = ''
  for (const b of bytes) s += String.fromCharCode(b)
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
}

async function signJwt(payload: Record<string, unknown>) {
  const header = { alg: 'HS256', typ: 'JWT' }
  const enc = new TextEncoder()
  const h = b64url(enc.encode(JSON.stringify(header)))
  const p = b64url(enc.encode(JSON.stringify(payload)))
  const data = `${h}.${p}`
  const key = await crypto.subtle.importKey('raw', enc.encode(JWT_SECRET), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign'])
  const sig = await crypto.subtle.sign('HMAC', key, enc.encode(data))
  return `${data}.${b64url(sig)}`
}

async function verifyJwt(token: string) {
  const parts = token.split('.')
  if (parts.length !== 3) throw new Error('bad token')
  const enc = new TextEncoder()
  const key = await crypto.subtle.importKey('raw', enc.encode(JWT_SECRET), { name: 'HMAC', hash: 'SHA-256' }, false, ['verify'])
  const sigBytes = Uint8Array.from(atob(parts[2].replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0))
  const ok = await crypto.subtle.verify('HMAC', key, sigBytes, enc.encode(`${parts[0]}.${parts[1]}`))
  if (!ok) throw new Error('bad sig')
  const payload = JSON.parse(atob(parts[1].replace(/-/g, '+').replace(/_/g, '/')))
  if (payload.exp && Date.now() / 1000 > payload.exp) throw new Error('expired')
  return payload
}

function hashStr(s: string) {
  // simple sha256 hex
  const enc = new TextEncoder()
  return crypto.subtle.digest('SHA-256', enc.encode(s)).then((b) =>
    Array.from(new Uint8Array(b)).map((x) => x.toString(16).padStart(2, '0')).join('')
  )
}

async function audit(action: string, adminId?: string, customerId?: string, licenseId?: string, details?: unknown) {
  await supabase.from('wm_audit_logs').insert({ admin_id: adminId ?? null, customer_id: customerId ?? null, license_id: licenseId ?? null, action, details: details ?? null })
}

async function requireAdmin(req: Request) {
  const auth = req.headers.get('Authorization') || ''
  const token = auth.replace(/^Bearer\s+/i, '')
  if (!token) throw new Error('missing token')
  const payload = await verifyJwt(token)
  if (payload.role !== 'super_admin') throw new Error('admin required')
  const { data } = await supabase.from('wm_admins').select('is_active').eq('id', payload.sub).maybeSingle()
  if (!data || !data.is_active) throw new Error('admin required')
  return { id: payload.sub }
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors })
  const url = new URL(req.url)
  const method = req.method
  const path = url.pathname.replace(/^\/functions\/v1\/api/, '').replace(/^\/api/, '') || '/'
  const segments = path.split('/').filter(Boolean)
  let body: any = null
  try { body = await req.json() } catch { body = null }

  try {
    // admin login
    if (method === 'POST' && path === '/admin/auth/login') {
      const masterKey = body?.master_key
      // bootstrap admin row
      const { data: existingAdmins, error: e1 } = await supabase.from('wm_admins').select('id').limit(1)
      console.log('admins existing', existingAdmins, e1)
      if (!existingAdmins || existingAdmins.length === 0) {
        const h = await hashStr(masterKey || '')
        const { data: ins, error: e2 } = await supabase.from('wm_admins').insert({ username: ADMIN_USERNAME || 'admin', password_hash: h, role: 'super_admin', is_active: true }).select()
        console.log('insert admin', ins, e2)
      }
      const { data: admin } = await supabase.from('wm_admins').select('*').eq('username', ADMIN_USERNAME || 'admin').maybeSingle()
      if (!admin || !admin.is_active) throw new Error('invalid master key')
      const h = await hashStr(masterKey || '')
      if (h !== admin.password_hash) throw new Error('invalid master key')
      await audit('admin.login', admin.id)
      const token = await signJwt({ sub: admin.id, role: 'super_admin', exp: Math.floor(Date.now() / 1000) + 86400 })
      return json({ access_token: token, token_type: 'bearer', expires_in: 86400 })
    }

    // licenses activate
    if (method === 'POST' && path === '/licenses/activate') {
      const code = (body?.activation_code || '').trim().toUpperCase()
      const codeHash = await hashStr(code)
      const { data: lic, error } = await supabase.from('wm_licenses').select('*').eq('license_code_hash', codeHash).maybeSingle()
      if (error || !lic) return json({ detail: 'Invalid activation code' }, 404)
      const now = new Date()
      if (['suspended', 'revoked'].includes(lic.status)) return json({ detail: `License ${lic.status}` }, 403)
      if (new Date(lic.expires_at) < now) {
        await supabase.from('wm_licenses').update({ status: 'expired' }).eq('id', lic.id)
        return json({ detail: 'License expired' }, 403)
      }
      const fpHash = await hashStr(body?.device_fingerprint || '')
      // existing computer
      const { data: existing } = await supabase.from('wm_computers').select('*').eq('license_id', lic.id).eq('device_fingerprint_hash', fpHash).maybeSingle()
      let computer = existing
      if (!computer) {
        const { count } = await supabase.from('wm_computers').select('id', { count: 'exact', head: true }).eq('license_id', lic.id).eq('status', 'active')
        if ((count ?? 0) >= lic.max_computers) return json({ detail: 'Computer limit exceeded' }, 403)
        const { data: c } = await supabase.from('wm_computers').insert({ license_id: lic.id, device_fingerprint_hash: fpHash, device_name: body?.device_name, operating_system: body?.operating_system, status: 'active' }).select().single()
        computer = c
      } else {
        await supabase.from('wm_computers').update({ last_seen_at: new Date().toISOString(), status: 'active', device_name: body?.device_name ?? existing.device_name, operating_system: body?.operating_system ?? existing.operating_system }).eq('id', existing.id)
      }
      await supabase.from('wm_licenses').update({ status: 'active' }).eq('id', lic.id)
      const { data: customer } = await supabase.from('wm_customers').select('*').eq('id', lic.customer_id).single()
      const token = await signJwt({ sub: computer.id, role: 'customer', license_id: lic.id, customer_id: lic.customer_id, exp: Math.floor(Date.now() / 1000) + 86400 })
      return json({ access_token: token, token_type: 'bearer', expires_in: 86400, license: lic, customer })
    }

    // licenses validate
    if (method === 'POST' && path === '/licenses/validate') {
      const auth = req.headers.get('Authorization') || ''
      const token = auth.replace(/^Bearer\s+/i, '')
      const payload = await verifyJwt(token)
      const { data: lic } = await supabase.from('wm_licenses').select('*').eq('id', payload.license_id).single()
      const now = new Date()
      const valid = lic && lic.status === 'active' && new Date(lic.expires_at) >= now
      return json({ valid, license: lic })
    }

    // customer routes
    if (path.startsWith('/customer')) {
      const auth = req.headers.get('Authorization') || ''
      const token = auth.replace(/^Bearer\s+/i, '')
      const payload = await verifyJwt(token)
      const licenseId = payload.license_id
      if (method === 'GET' && path === '/customer/profile') {
        const { data } = await supabase.from('wm_customers').select('*').eq('id', payload.customer_id).single()
        return json(data)
      }
      if (method === 'GET' && path === '/customer/license') {
        const { data } = await supabase.from('wm_licenses').select('*').eq('id', licenseId).single()
        return json(data)
      }
      if (method === 'GET' && path === '/customer/computers') {
        const { data } = await supabase.from('wm_computers').select('*').eq('license_id', licenseId)
        return json(data)
      }
      if (method === 'GET' && path === '/customer/whatsapp-slots') {
        const { data } = await supabase.from('wm_whatsapp_slots').select('*').eq('license_id', licenseId).order('slot_number')
        return json(data)
      }
      if (method === 'GET' && segments[0] === 'customer' && segments[1] === 'whatsapp-slots' && segments[2]) {
        const { data } = await supabase.from('wm_whatsapp_slots').select('*').eq('id', segments[2]).eq('license_id', licenseId).maybeSingle()
        if (!data) return json({ detail: 'Slot not found' }, 404)
        return json(data)
      }
    }

    // admin routes (require admin)
    if (path.startsWith('/admin') && path !== '/admin/auth/login') {
      const user = await requireAdmin(req)
      const adminId = user.id

      if (method === 'GET' && path === '/admin/dashboard') {
        const [cust, lic, comp, slot] = await Promise.all([
          supabase.from('wm_customers').select('id', { count: 'exact', head: true }),
          supabase.from('wm_licenses').select('id,status,expires_at'),
          supabase.from('wm_computers').select('id', { count: 'exact', head: true }),
          supabase.from('wm_whatsapp_slots').select('id', { count: 'exact', head: true }),
        ])
        const now = new Date()
        const soon = new Date(now.getTime() + 14 * 86400000)
        const active = (lic.data || []).filter((l: any) => l.status === 'active').length
        const expired = (lic.data || []).filter((l: any) => l.status === 'expired').length
        const suspended = (lic.data || []).filter((l: any) => l.status === 'suspended').length
        const expiring = (lic.data || []).filter((l: any) => new Date(l.expires_at) <= soon && new Date(l.expires_at) >= now).length
        return json({ total_customers: cust.count ?? 0, active_licenses: active, expired_licenses: expired, suspended_licenses: suspended, total_computers: comp.count ?? 0, total_slots: slot.count ?? 0, expiring_soon: expiring })
      }

      if (method === 'POST' && path === '/admin/customers') {
        const { data, error } = await supabase.from('wm_customers').insert(body).select().single()
        if (error) throw new Error(error.message)
        await audit('customer.create', adminId, data.id, undefined, body)
        return json(data)
      }
      if (method === 'GET' && path === '/admin/customers') {
        const { data } = await supabase.from('wm_customers').select('*').order('created_at', { ascending: false })
        return json(data)
      }
      if (method === 'GET' && segments[0] === 'admin' && segments[1] === 'customers' && segments[2]) {
        const { data } = await supabase.from('wm_customers').select('*').eq('id', segments[2]).maybeSingle()
        return json(data)
      }
      if (method === 'PUT' && segments[0] === 'admin' && segments[1] === 'customers' && segments[2]) {
        const { data, error } = await supabase.from('wm_customers').update(body).eq('id', segments[2]).select().single()
        if (error) throw new Error(error.message)
        await audit('customer.update', adminId, segments[2], undefined, body)
        return json(data)
      }

      if (method === 'POST' && path === '/admin/licenses') {
        const code = 'WM-' + Array.from({ length: 3 }, () => Math.random().toString(36).substring(2, 6).toUpperCase()).join('-')
        const codeHash = await hashStr(code)
        const { data, error } = await supabase.from('wm_licenses').insert({ ...body, license_code_hash: codeHash, status: 'pending' }).select().single()
        if (error) throw new Error(error.message)
        const maxSlots = body.max_whatsapp_slots || 1
        for (let i = 1; i <= maxSlots; i++) {
          await supabase.from('wm_whatsapp_slots').insert({ license_id: data.id, slot_number: i, display_name: `Slot ${i}`, is_enabled: true, browser_profile_id: `slot_${data.id}_${i}` })
        }
        await audit('license.create', adminId, body.customer_id, data.id, { code })
        return json({ license: data, activation_code: code })
      }
      if (method === 'GET' && path === '/admin/licenses') {
        const { data } = await supabase.from('wm_licenses').select('*').order('created_at', { ascending: false })
        return json(data)
      }
      if (method === 'PUT' && segments[0] === 'admin' && segments[1] === 'licenses' && segments[2] && segments[3] === undefined) {
        const { data, error } = await supabase.from('wm_licenses').update(body).eq('id', segments[2]).select().single()
        if (error) throw new Error(error.message)
        await audit('license.update', adminId, undefined, segments[2], body)
        return json(data)
      }
      // license actions
      if (method === 'POST' && segments[0] === 'admin' && segments[1] === 'licenses' && segments[3] === 'regenerate-code') {
        const licId = segments[2]
        const code = 'WM-' + Array.from({ length: 3 }, () => Math.random().toString(36).substring(2, 6).toUpperCase()).join('-')
        const codeHash = await hashStr(code)
        await supabase.from('wm_licenses').update({ license_code_hash: codeHash }).eq('id', licId)
        await audit('license.regenerate_code', adminId, undefined, licId, { code })
        return json({ activation_code: code })
      }
      if (method === 'POST' && segments[0] === 'admin' && segments[1] === 'licenses' && segments[3]) {
        const licId = segments[2]
        const action = segments[3]
        if (action === 'renew') {
          const { data: lic } = await supabase.from('wm_licenses').select('*').eq('id', licId).single()
          await supabase.from('wm_license_renewals').insert({ license_id: licId, old_expiration_date: lic.expires_at, new_expiration_date: body.new_expires_at, renewed_by: adminId })
          const { data } = await supabase.from('wm_licenses').update({ expires_at: body.new_expires_at, status: 'active' }).eq('id', licId).select().single()
          await audit('license.renew', adminId, undefined, licId, body)
          return json({ message: 'renewed' })
        }
        const statusMap: Record<string, string> = { suspend: 'suspended', reactivate: 'active', revoke: 'revoked' }
        if (statusMap[action]) {
          const { data } = await supabase.from('wm_licenses').update({ status: statusMap[action] }).eq('id', licId).select().single()
          await audit(`license.${action}`, adminId, undefined, licId)
          return json({ message: action + 'd' })
        }
      }
      // slots
      if (method === 'GET' && segments[0] === 'admin' && segments[1] === 'licenses' && segments[3] === 'slots') {
        const { data } = await supabase.from('wm_whatsapp_slots').select('*').eq('license_id', segments[2]).order('slot_number')
        return json(data)
      }
      if (method === 'POST' && segments[0] === 'admin' && segments[1] === 'licenses' && segments[3] === 'slots') {
        const licId = segments[2]
        const { data: lic } = await supabase.from('wm_licenses').select('*').eq('id', licId).single()
        const { count } = await supabase.from('wm_whatsapp_slots').select('id', { count: 'exact', head: true }).eq('license_id', licId)
        if ((count ?? 0) >= lic.max_whatsapp_slots) return json({ detail: 'Slot limit exceeded' }, 400)
        const profileId = `slot_${licId}_${body.slot_number}`
        const { data, error } = await supabase.from('wm_whatsapp_slots').insert({ license_id: licId, slot_number: body.slot_number, display_name: body.display_name, is_enabled: body.is_enabled ?? true, browser_profile_id: profileId }).select().single()
        if (error) throw new Error(error.message)
        await audit('slot.create', adminId, undefined, licId, body)
        return json(data)
      }
      if (method === 'PUT' && segments[0] === 'admin' && segments[1] === 'whatsapp-slots' && segments[2]) {
        const { data, error } = await supabase.from('wm_whatsapp_slots').update(body).eq('id', segments[2]).select().single()
        if (error) throw new Error(error.message)
        await audit('slot.update', adminId, undefined, data.license_id, body)
        return json(data)
      }
      if (method === 'DELETE' && segments[0] === 'admin' && segments[1] === 'whatsapp-slots' && segments[2]) {
        const { data: slot } = await supabase.from('wm_whatsapp_slots').select('*').eq('id', segments[2]).maybeSingle()
        await supabase.from('wm_whatsapp_slots').delete().eq('id', segments[2])
        await audit('slot.delete', adminId, undefined, slot?.license_id, { slot_id: segments[2] })
        return json({ message: 'deleted' })
      }
      // computers
      if (method === 'GET' && path === '/admin/computers') {
        let q = supabase.from('wm_computers').select('*')
        if (url.searchParams.get('license_id')) q = q.eq('license_id', url.searchParams.get('license_id'))
        const { data } = await q
        return json(data)
      }
      if (method === 'POST' && segments[0] === 'admin' && segments[1] === 'computers' && segments[3] === 'release') {
        await supabase.from('wm_computers').update({ status: 'released' }).eq('id', segments[2])
        await audit('computer.release', adminId, undefined, undefined, { computer_id: segments[2] })
        return json({ message: 'released' })
      }
      // audit logs
      if (method === 'GET' && path === '/admin/audit-logs') {
        const limit = parseInt(url.searchParams.get('limit') || '100')
        const { data } = await supabase.from('wm_audit_logs').select('*').order('created_at', { ascending: false }).limit(limit)
        return json(data)
      }
    }

    return json({ detail: 'Not found' }, 404)
  } catch (e) {
    return json({ detail: String(e?.message ?? e) }, 500)
  }
})

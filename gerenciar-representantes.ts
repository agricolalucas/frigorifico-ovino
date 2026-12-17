const siteOrigin = 'https://agricolalucas.github.io';
const cors = {
  'Access-Control-Allow-Origin': siteOrigin,
  'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type',
  'Cache-Control': 'no-store',
};

const json = (body: unknown, status = 200) => Response.json(body,{status,headers:cors});
const cleanText = (value: unknown) => typeof value==='string' ? value.trim().replace(/\s+/g,' ') : '';
const cleanEmail = (value: unknown) => typeof value==='string' ? value.trim().toLowerCase() : '';
const validEmail = (value: string) => value.length<=254 && /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value);
const accountRole = (user: AuthUser) => {
  if (user.app_metadata?.frigorifico_admin===true) return null;
  if (user.app_metadata?.frigorifico_funcionario===true) return 'employee';
  if (user.app_metadata?.frigorifico_representante===true) return 'representative';
  return null;
};

const representativeRecord = (user: AuthUser) => ({
  id:user.id,
  name:typeof user.user_metadata?.frigovino_nome==='string' ? user.user_metadata.frigovino_nome.slice(0,120) : '',
  email:user.email || '',
  role:accountRole(user),
  company:cleanText(user.app_metadata?.frigovino_empresa),
  contactEmail:cleanEmail(user.app_metadata?.frigovino_email_contato),
  contact:cleanText(user.app_metadata?.frigovino_contato),
  created_at:user.created_at || '',
});

type AuthUser = {
  id: string;
  email?: string;
  created_at?: string;
  user_metadata?: Record<string, unknown>;
  app_metadata?: Record<string, unknown>;
};

Deno.serve(async request=>{
  const origin = request.headers.get('origin');
  if (origin && origin!==siteOrigin) return json({error:'Origem não autorizada.'},403);
  if (request.method==='OPTIONS') return new Response(null,{status:204,headers:cors});
  if (request.method!=='GET' && request.method!=='POST') return json({error:'Método não permitido.'},405);

  const authorization = request.headers.get('authorization') || '';
  if (!/^Bearer \S+$/.test(authorization)) return json({error:'Entre como administrador.'},401);
  const projectUrl = Deno.env.get('SUPABASE_URL');
  const serverKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!projectUrl || !serverKey) return json({error:'Serviço de cadastro indisponível.'},503);
  try {
    const current = await fetch(projectUrl+'/auth/v1/user',{
      headers:{apikey:serverKey,authorization},signal:AbortSignal.timeout(7500)
    });
    if (!current.ok) return json({error:'Sessão inválida. Entre novamente.'},401);
    const caller: AuthUser = await current.json();
    if (!caller.id || caller.app_metadata?.frigorifico_admin!==true) return json({error:'Acesso exclusivo do administrador.'},403);
    const adminHeaders = {apikey:serverKey,authorization:'Bearer '+serverKey,'Content-Type':'application/json'};
    if (request.method==='GET') {
      const representatives = [];
      const perPage = 100;
      for (let page=1;;page++) {
        const result = await fetch(projectUrl+'/auth/v1/admin/users?page='+page+'&per_page='+perPage,{
          headers:adminHeaders,signal:AbortSignal.timeout(7500)
        });
        if (!result.ok) return json({error:'Não foi possível listar os representantes.'},502);
        const {users} = await result.json() as {users:AuthUser[]};
        for (const user of users) {
          if (accountRole(user)) {
            representatives.push(representativeRecord(user));
          }
        }
        if (users.length<perPage) return json({representatives});
      }
    }

    let payload: unknown;
    try { payload = await request.json(); } catch { return json({error:'Confira os dados do cadastro.'},400); }
    if (!payload || typeof payload!=='object') return json({error:'Confira os dados do cadastro.'},400);
    const input = payload as Record<string,unknown>;
    if (input.action==='reset_password') {
      const id = typeof input.user_id==='string' ? input.user_id : '';
      const password = typeof input.password==='string' ? input.password : '';
      if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id)
        || password.length<12 || new TextEncoder().encode(password).length>72) {
        return json({error:'Selecione um acesso válido e informe uma senha com pelo menos 12 caracteres e até 72 bytes.'},400);
      }
      const userUrl = projectUrl+'/auth/v1/admin/users/'+id;
      const target = await fetch(userUrl,{headers:adminHeaders,signal:AbortSignal.timeout(7500)});
      if (target.status===404) return json({error:'Acesso não encontrado.'},404);
      if (!target.ok) return json({error:'Não foi possível consultar o acesso.'},502);
      const user: AuthUser = await target.json();
      if (user.id!==id || !accountRole(user)) return json({error:'Somente acessos de representantes e funcionários podem ser redefinidos.'},403);
      const updated = await fetch(userUrl,{
        method:'PUT',headers:adminHeaders,signal:AbortSignal.timeout(7500),body:JSON.stringify({password})
      });
      if (!updated.ok) {
        const error = await updated.json().catch(()=>({}));
        if (['weak_password','validation_failed','same_password'].includes(error.error_code || error.code)) {
          return json({error:'Escolha uma nova senha forte e diferente da anterior.'},400);
        }
        return json({error:'Não foi possível atualizar a senha. Tente novamente.'},502);
      }
      return json({success:true});
    }
    if (input.action!==undefined) return json({error:'Ação inválida.'},400);
    const role = input.role ?? 'representative';
    if (role!=='representative' && role!=='employee') return json({error:'Selecione um perfil válido.'},400);
    const name = cleanText(input.name);
    const email = cleanEmail(input.email);
    const company = cleanText(input.company);
    const contactEmail = cleanEmail(input.contactEmail);
    const contact = cleanText(input.contact);
    const password = typeof input.password==='string'?input.password:'';
    const passwordLength = new TextEncoder().encode(password).length;
    if (name.length<1 || name.length>120 || !validEmail(email)
      || password.length<12 || passwordLength>72) {
      return json({error:'Informe nome, login com e-mail válido e senha inicial de pelo menos 12 caracteres, limitada a 72 bytes.'},400);
    }
    const hasCompanyDetails = ['company','contactEmail','contact'].some(field=>Object.hasOwn(input,field));
    const appMetadata: Record<string,unknown> = role==='employee'
      ? {frigorifico_funcionario:true}
      : {frigorifico_representante:true};
    if (hasCompanyDetails) {
      if (!company || company.length>160 || !validEmail(contactEmail) || !contact || contact.length>60) {
        return json({error:'Informe empresa, e-mail de contato válido e telefone ou WhatsApp.'},400);
      }
      appMetadata.frigovino_empresa = company;
      appMetadata.frigovino_email_contato = contactEmail;
      appMetadata.frigovino_contato = contact;
    }
    const created = await fetch(projectUrl+'/auth/v1/admin/users',{
      method:'POST',headers:adminHeaders,signal:AbortSignal.timeout(7500),
      body:JSON.stringify({email,password,email_confirm:true,user_metadata:{frigovino_nome:name},
        app_metadata:appMetadata})
    });
    if (!created.ok) {
      const error = await created.json().catch(()=>({}));
      if (['email_exists','user_already_exists'].includes(error.error_code || error.code)) return json({error:'Este e-mail já tem um acesso cadastrado.'},409);
      if (['weak_password','validation_failed'].includes(error.error_code || error.code)) return json({error:'Confira o e-mail e use uma senha inicial mais forte.'},400);
      return json({error:'Não foi possível criar o acesso.'},502);
    }
    const user: AuthUser = await created.json();
    return json({representative:representativeRecord(user)},201);
  } catch {
    return json({error:'O serviço de cadastro está indisponível. Atualize a lista antes de tentar novamente.'},502);
  }
});

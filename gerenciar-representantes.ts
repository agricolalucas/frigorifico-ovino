const siteOrigin = 'https://agricolalucas.github.io';
const cors = {
  'Access-Control-Allow-Origin': siteOrigin,
  'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
  'Access-Control-Allow-Headers': 'authorization, apikey, content-type',
  'Cache-Control': 'no-store',
};

const json = (body: unknown, status = 200) => Response.json(body,{status,headers:cors});
const representativeRecord = (user: AuthUser) => ({
  id:user.id,
  name:typeof user.user_metadata?.frigovino_nome==='string' ? user.user_metadata.frigovino_nome.slice(0,120) : '',
  email:user.email || '',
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
          if (user.app_metadata?.frigorifico_representante===true && user.app_metadata?.frigorifico_admin!==true) {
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
    const name = typeof input.name==='string'?input.name.trim().replace(/\s+/g,' '):'';
    const email = typeof input.email==='string'?input.email.trim().toLowerCase():'';
    const password = typeof input.password==='string'?input.password:'';
    const passwordLength = new TextEncoder().encode(password).length;
    if (name.length<1 || name.length>120 || email.length>254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)
      || password.length<12 || passwordLength>72) {
      return json({error:'Informe nome, e-mail válido e senha inicial de pelo menos 12 caracteres, limitada a 72 bytes.'},400);
    }
    const created = await fetch(projectUrl+'/auth/v1/admin/users',{
      method:'POST',headers:adminHeaders,signal:AbortSignal.timeout(7500),
      body:JSON.stringify({email,password,email_confirm:true,user_metadata:{frigovino_nome:name},
        app_metadata:{frigorifico_representante:true}})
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

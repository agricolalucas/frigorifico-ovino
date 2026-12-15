create table public.ovino_scale_labels (
  id uuid primary key,
  product_id uuid not null references public.ovino_products(id),
  product_name text not null,
  product_code text,
  weight_grams integer not null check (weight_grams between 1 and 999999999),
  source text not null check (source in ('serial','manual')),
  weighed_at timestamptz not null default now(),
  created_by uuid not null
);

alter table public.ovino_scale_labels enable row level security;
revoke all on public.ovino_scale_labels from public, anon, authenticated;

create function public.ovino_register_scale_label(
  label_id uuid, selected_product uuid, grams integer, weight_source text
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  operator_id uuid := auth.uid();
  result public.ovino_scale_labels%rowtype;
begin
  if operator_id is null or
    (auth.jwt()->'app_metadata'->'frigorifico_admin') is distinct from 'true'::jsonb then
    raise exception 'A pesagem é exclusiva da operação autorizada.' using errcode = '42501';
  end if;

  insert into public.ovino_scale_labels
    (id, product_id, product_name, product_code, weight_grams, source, created_by)
  select label_id, p.id, p.name, p.code, grams, weight_source, operator_id
  from public.ovino_products p where p.id = selected_product
  on conflict (id) do nothing;

  select * into result from public.ovino_scale_labels
  where id = label_id and created_by = operator_id and product_id = selected_product
    and weight_grams = grams and source = weight_source;
  if not found then
    raise exception 'Não foi possível registrar esta pesagem.' using errcode = '22023';
  end if;
  return jsonb_build_object('id',result.id,'product',result.product_name,'code',result.product_code,
    'grams',result.weight_grams,'source',result.source,'weighed_at',result.weighed_at);
end;
$$;

create function public.ovino_read_scale_label(label_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id',p.id,'product',p.product_name,'code',p.product_code,'grams',p.weight_grams,
    'source',p.source,'weighed_at',p.weighed_at)
  from public.ovino_scale_labels p where p.id = label_id;
$$;

revoke all on function public.ovino_register_scale_label(uuid,uuid,integer,text) from public, anon, authenticated;
grant execute on function public.ovino_register_scale_label(uuid,uuid,integer,text) to authenticated;
revoke all on function public.ovino_read_scale_label(uuid) from public, anon, authenticated;
grant execute on function public.ovino_read_scale_label(uuid) to anon, authenticated;
notify pgrst, 'reload schema';

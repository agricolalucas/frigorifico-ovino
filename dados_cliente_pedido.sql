alter table public.ovino_sales_orders add column buyer_snapshot jsonb;

create or replace function public.ovino_fill_order_buyer() returns trigger
language plpgsql security invoker set search_path = '' as $$
declare
  customer public.ovino_buyers%rowtype;
begin
  if new.buyer_id is null then
    return new;
  end if;
  select * into customer from public.ovino_buyers where id = new.buyer_id;
  if not found then
    raise exception 'Selecione um comprador cadastrado.' using errcode = '22023';
  end if;
  new.buyer := customer.name;
  new.document := customer.document;
  new.contact := concat_ws(' · ', nullif(customer.phone,''), nullif(customer.email,''));
  new.buyer_snapshot := jsonb_build_object(
    'name',customer.name,'document',customer.document,'phone',customer.phone,'email',customer.email,
    'details',jsonb_build_object(
      'street',customer.details->'street','number',customer.details->'number',
      'extra',customer.details->'extra','district',customer.details->'district',
      'city',customer.details->'city','uf',customer.details->'uf','zip',customer.details->'zip',
      'address',customer.details->'address','contactName',customer.details->'contactName',
      'contacts',customer.details->'contacts','emails',customer.details->'emails'
    )
  );
  return new;
end;
$$;
revoke execute on function public.ovino_fill_order_buyer() from public, anon, authenticated;

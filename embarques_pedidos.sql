create table public.ovino_order_shipments (
  order_id uuid primary key references public.ovino_sales_orders (id),
  order_revision integer not null,
  shipped_on date not null,
  items jsonb not null,
  weights_kg jsonb not null,
  total_kg numeric(12,3) not null check (total_kg > 0),
  revision integer not null default 1
);

alter table public.ovino_order_shipments enable row level security;
revoke all on public.ovino_order_shipments from public, anon, authenticated;
grant select on public.ovino_order_shipments to authenticated;
grant insert (order_id, order_revision, shipped_on, weights_kg),
  update (shipped_on, weights_kg) on public.ovino_order_shipments to authenticated;

create policy ovino_shipments_staff on public.ovino_order_shipments
  for all to authenticated
  using (
    (select auth.jwt()->'app_metadata') @> '{"frigorifico_admin":true}'::jsonb
    or (select auth.jwt()->'app_metadata') @> '{"frigorifico_funcionario":true}'::jsonb
  );

create function public.ovino_validate_order_shipment() returns trigger
language plpgsql security invoker set search_path = '' as $$
declare
  sales_order public.ovino_sales_orders%rowtype;
  weight jsonb;
  kg numeric;
begin
  select * into sales_order from public.ovino_sales_orders where id = new.order_id;
  if not found or sales_order.cancelled_at is not null then
    raise exception 'Selecione um pedido ativo.' using errcode = '22023';
  end if;
  if tg_op = 'INSERT' then
    if sales_order.revision is distinct from new.order_revision then
      raise exception 'O pedido mudou. Atualize a lista e reabra o embarque.' using errcode = '22023';
    end if;
    new.items := sales_order.items;
  else
    new.revision := old.revision + 1;
  end if;
  if jsonb_typeof(new.weights_kg) is distinct from 'array' then
    raise exception 'Informe o peso real de cada item.' using errcode = '22023';
  end if;
  if jsonb_array_length(new.weights_kg) <> jsonb_array_length(new.items) then
    raise exception 'Informe o peso real de cada item.' using errcode = '22023';
  end if;
  new.total_kg := 0;
  for weight in select value from jsonb_array_elements(new.weights_kg) loop
    if jsonb_typeof(weight) is distinct from 'number' then
      raise exception 'Informe o peso real de cada item.' using errcode = '22023';
    end if;
    kg := weight::numeric;
    if kg < 0 or kg > 999999 or kg <> round(kg, 3) then
      raise exception 'Confira os pesos e use até três casas decimais.' using errcode = '22023';
    end if;
    new.total_kg := new.total_kg + kg;
  end loop;
  if new.total_kg <= 0 then
    raise exception 'O peso total carregado precisa ser maior que zero.' using errcode = '22023';
  end if;
  return new;
end;
$$;
revoke execute on function public.ovino_validate_order_shipment() from public, anon, authenticated;

create trigger ovino_validate_order_shipment before insert or update on public.ovino_order_shipments
  for each row execute function public.ovino_validate_order_shipment();

notify pgrst, 'reload schema';

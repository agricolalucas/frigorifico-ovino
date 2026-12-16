-- Status de entrega consultável sem expor pesos, preços ou dados de embarque.
-- RLS herda a visibilidade dos pedidos; apenas o processo de embarque escreve.
begin;
lock table public.ovino_order_shipments in share row exclusive mode;

create table public.ovino_order_delivery_status (
  order_id uuid primary key
    references public.ovino_sales_orders(id)
    references public.ovino_order_shipments(order_id) on delete cascade
);
alter table public.ovino_order_delivery_status enable row level security;
revoke all on public.ovino_order_delivery_status from public, anon, authenticated;
grant select on public.ovino_order_delivery_status to authenticated;

create policy ovino_delivery_status_read on public.ovino_order_delivery_status
for select to authenticated
using (exists (
  select 1 from public.ovino_sales_orders o
  where o.id = ovino_order_delivery_status.order_id
));

create function frigovino_private.sync_order_delivery_status()
returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  -- O acesso ao embarque é controlado pela política existente para a equipe.
  if (select auth.jwt()->>'role') = 'authenticated' and (
    (select auth.uid()) is null or not coalesce(
      (select auth.jwt()->'app_metadata') @> '{"frigorifico_admin":true}'::jsonb
      or (select auth.jwt()->'app_metadata') @> '{"frigorifico_funcionario":true}'::jsonb,
      false
    )
  ) then
    raise exception 'Sem permissão para lançar embarque.' using errcode = '42501';
  end if;
  insert into public.ovino_order_delivery_status(order_id)
  values (new.order_id) on conflict (order_id) do nothing;
  return new;
end;
$$;
revoke all on function frigovino_private.sync_order_delivery_status() from public, anon, authenticated;
create trigger ovino_sync_delivery_status
after insert on public.ovino_order_shipments
for each row execute function frigovino_private.sync_order_delivery_status();

insert into public.ovino_order_delivery_status(order_id)
select order_id from public.ovino_order_shipments
on conflict (order_id) do nothing;

notify pgrst, 'reload schema';
commit;

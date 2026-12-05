alter table public.ovino_buyers add column details jsonb not null default '{}'::jsonb
  check (jsonb_typeof(details) = 'object' and char_length(details::text) <= 6000);
grant insert (details), update (details) on public.ovino_buyers to authenticated;

alter table public.ovino_buyers drop constraint ovino_buyers_document_check;
alter table public.ovino_buyers add constraint ovino_buyers_document_check
  check (document ~ '^([0-9]{11}|[A-Z0-9]{12}[0-9]{2})?$');
alter table public.ovino_sales_orders drop constraint ovino_sales_orders_document_check;
alter table public.ovino_sales_orders add constraint ovino_sales_orders_document_check
  check (document ~ '^([0-9]{11}|[A-Z0-9]{12}[0-9]{2})?$');

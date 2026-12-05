alter table public.ovino_buyers add column created_by uuid default null;
alter table public.ovino_buyers alter column created_by set default auth.uid();
create index ovino_buyers_owner_idx on public.ovino_buyers(created_by);
create policy ovino_buyers_representative_update on public.ovino_buyers for update to authenticated
  using (created_by = (select auth.uid()) and
    (select auth.jwt()->'app_metadata'->'frigorifico_representante') = 'true'::jsonb)
  with check (created_by = (select auth.uid()) and
    (select auth.jwt()->'app_metadata'->'frigorifico_representante') = 'true'::jsonb);

alter policy ovino_products_create on public.ovino_products
  with check ((select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb);
alter policy ovino_terms_create on public.ovino_payment_terms
  with check ((select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb);

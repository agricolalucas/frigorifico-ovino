create table public.ovino_cnae (
  code text primary key check (code ~ '^[0-9]{7}$'),
  name text not null check (char_length(name) between 1 and 160 and name = btrim(name)),
  search_name text generated always as (
    translate(lower(name), 'áàâãäéèêëíìîïóòôõöúùûüçñ', 'aaaaaeeeeiiiiooooouuuucn')
  ) stored
);

alter table public.ovino_cnae enable row level security;
revoke all on public.ovino_cnae from public, anon, authenticated;
grant select on public.ovino_cnae to authenticated;
grant insert (code, name) on public.ovino_cnae to authenticated;

create policy ovino_cnae_read on public.ovino_cnae for select to authenticated
using (
  (select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb
  or (select auth.jwt()->'app_metadata'->'frigorifico_representante') = 'true'::jsonb
);
create policy ovino_cnae_create on public.ovino_cnae for insert to authenticated
with check (
  (select auth.jwt()->'app_metadata'->'frigorifico_admin') = 'true'::jsonb
  or (select auth.jwt()->'app_metadata'->'frigorifico_representante') = 'true'::jsonb
);

insert into public.ovino_cnae (code, name)
select regexp_replace(details #>> '{billing,cnaeCode}', '[^0-9]', '', 'g'),
       btrim(details #>> '{billing,cnaeName}')
from public.ovino_buyers
where btrim(details #>> '{billing,cnaeCode}') ~ '^([0-9]{7}|[0-9]{4}-[0-9]/[0-9]{2})$'
  and char_length(btrim(details #>> '{billing,cnaeName}')) between 1 and 160
order by id
on conflict (code) do nothing;

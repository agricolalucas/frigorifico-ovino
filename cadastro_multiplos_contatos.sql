alter table public.ovino_buyers drop constraint ovino_buyers_details_check;
alter table public.ovino_buyers add constraint ovino_buyers_details_check check (
  jsonb_typeof(details) = 'object'
  and char_length(details::text) <= 18000
  and case
    when not (details ? 'contacts') then true
    when jsonb_typeof(details->'contacts') = 'array' then jsonb_array_length(details->'contacts') <= 12
    else false
  end
);

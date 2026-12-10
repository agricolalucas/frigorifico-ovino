-- Restore only values changed by the prior conversion and still present.
-- Pernil and Carcaça Inteira were edited after that conversion.
update public.ovino_products product
set unit_price = previous.converted_price / 10
from (values
  ('00102',599.00), ('00201',539.00), ('00301',580.00), ('00401',885.00),
  ('00402',950.00), ('00403',820.00), ('00501',780.00), ('00601',550.00),
  ('00602',320.00), ('00701',699.00), ('00801',495.00), ('00902',549.00),
  ('01001',580.00)
) as previous(code,converted_price)
where product.code = previous.code and product.unit = 'cx'
  and product.box_weight_kg = 10 and product.unit_price = previous.converted_price;

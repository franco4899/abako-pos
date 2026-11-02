-- Feature "Vencimientos" (Inventario → Por vencer, aviso en Inicio).
--
-- Un mismo producto puede tener unidades que vencen en fechas distintas, así
-- que el vencimiento se guarda por lote: cuántas unidades entraron y cuándo
-- vencen. Las ventas no dicen de qué lote salen; la app supone que se vende
-- primero lo que vence antes (como se acomoda en el estante) y reparte el
-- stock actual desde el lote que vence más tarde.
--
-- Un lote se carga al crear el producto (stock inicial), al recibir una orden
-- de compra, o a mano para anotar cuándo vence el stock que ya había. Cargar
-- un lote NO mueve stock: el stock sigue saliendo de movimientos_stock.

alter table productos add column if not exists controla_vencimiento boolean not null default false;
alter table productos add column if not exists aviso_vencimiento_dias integer not null default 30;

create table if not exists lotes_vencimiento (
  id uuid primary key,
  producto_id uuid not null references productos(id),
  deposito_id uuid not null references depositos(id),
  cantidad numeric(12,2) not null,
  vence_en date not null,
  origen text not null, -- 'stock_inicial' | 'compra' | 'manual'
  orden_id uuid,
  creado_por text,
  creado_en timestamptz not null default now()
);

alter table lotes_vencimiento enable row level security;

create policy lotes_vencimiento_select on lotes_vencimiento for select to authenticated using (true);
create policy lotes_vencimiento_insert on lotes_vencimiento for insert to authenticated with check (true);
-- Update permitido para corregir una fecha o cantidad mal cargada.
create policy lotes_vencimiento_update on lotes_vencimiento for update to authenticated using (true) with check (true);

-- IMPORTANTE: además de este script, agregar
--   select * from lotes_vencimiento
-- al stream "global" en el dashboard de PowerSync (Sync Rules / Sync
-- Streams) y volver a deployarlo. productos ya está con select *, así que
-- sus columnas nuevas viajan solas.
alter publication powersync add table lotes_vencimiento;

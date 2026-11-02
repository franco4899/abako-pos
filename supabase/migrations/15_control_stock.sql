-- Feature "Control de stock" (Inventario → Control de stock).
--
-- Hasta acá el stock se corregía desde "Editar producto" y quedaba un
-- movimiento 'ajuste' sin motivo ni autor (122 así entre septiembre y
-- octubre). Ahora el stock no se toca más desde el formulario: cada ajuste
-- se registra con su causa, una nota opcional y quién lo hizo, y los conteos
-- por categoría quedan agrupados.
--
-- motivo sigue siendo 'ajuste' (así no cambia nada de lo que ya suma stock,
-- Reportes ni la ficha del producto); el detalle va en `causa`:
--   'stock_inicial' | 'conteo' | 'roto' | 'vencido' | 'faltante'
--   | 'uso_interno' | 'error_carga' | 'sobrante' | 'reversion'
alter table movimientos_stock add column if not exists causa text;
alter table movimientos_stock add column if not exists nota text;
alter table movimientos_stock add column if not exists creado_por text;
alter table movimientos_stock add column if not exists conteo_id uuid;

-- Un conteo de una categoría (o de todo, categoria = null). Mientras está
-- 'en_curso' se puede seguir otro día o desde otro dispositivo; al aplicarlo
-- se generan los ajustes (motivo 'ajuste', causa 'conteo', conteo_id).
create table if not exists conteos_stock (
  id uuid primary key,
  deposito_id uuid not null references depositos(id),
  categoria text,
  estado text not null, -- 'en_curso' | 'aplicado' | 'cancelado'
  creado_por text,
  creado_en timestamptz not null default now(),
  cerrado_por text,
  cerrado_en timestamptz
);

-- Lo contado de cada producto en un conteo. stock_sistema es el stock que
-- había cuando se contó: al aplicar, el ajuste es cantidad - stock_sistema,
-- así las ventas hechas después de contar no se pisan.
create table if not exists conteo_items (
  id uuid primary key,
  conteo_id uuid not null references conteos_stock(id),
  producto_id uuid not null references productos(id),
  cantidad numeric(12,2) not null,
  stock_sistema numeric(12,2) not null,
  contado_por text,
  contado_en timestamptz not null default now()
);

alter table conteos_stock enable row level security;
alter table conteo_items enable row level security;

-- A diferencia de movimientos_stock, estas sí se actualizan (estado del
-- conteo, recontar un producto). Los ajustes que generan siguen siendo
-- append-only en movimientos_stock.
create policy conteos_stock_select on conteos_stock for select to authenticated using (true);
create policy conteos_stock_insert on conteos_stock for insert to authenticated with check (true);
create policy conteos_stock_update on conteos_stock for update to authenticated using (true) with check (true);

create policy conteo_items_select on conteo_items for select to authenticated using (true);
create policy conteo_items_insert on conteo_items for insert to authenticated with check (true);
create policy conteo_items_update on conteo_items for update to authenticated using (true) with check (true);

-- IMPORTANTE: además de este script, agregar
--   select * from conteos_stock
--   select * from conteo_items
-- al stream "global" en el dashboard de PowerSync (Client Auth → Sync
-- Streams) y volver a deployarlo — si no, las tablas quedan vacías en el
-- cliente sin ningún error visible. movimientos_stock ya está en el stream
-- con select *, así que sus columnas nuevas viajan solas.
alter publication powersync add table conteos_stock;
alter publication powersync add table conteo_items;

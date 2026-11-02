-- Órdenes de compra rediseñadas: la orden se guarda sola como 'borrador'
-- mientras se arma (antes vivía solo en la pantalla y se perdía al salir).
--
-- estado: 'borrador' | 'pendiente' | 'recibida' | 'cancelada'
--
-- Mientras la orden no se recibió, sus renglones se pueden corregir
-- (cantidad, costo) o quitar. Una vez recibida queda fija.
--
-- Los drop van primero porque en la base real ya había una policy
-- orden_compra_items_update creada a mano (la migración original fallaba
-- con 42710); así el script se puede correr más de una vez.
drop policy if exists orden_compra_items_update on orden_compra_items;
drop policy if exists orden_compra_items_delete on orden_compra_items;
drop policy if exists ordenes_compra_delete on ordenes_compra;

create policy orden_compra_items_update on orden_compra_items for update to authenticated
  using (exists (select 1 from ordenes_compra o
                 where o.id = orden_id and o.estado in ('borrador', 'pendiente')))
  with check (exists (select 1 from ordenes_compra o
                      where o.id = orden_id and o.estado in ('borrador', 'pendiente')));

create policy orden_compra_items_delete on orden_compra_items for delete to authenticated
  using (exists (select 1 from ordenes_compra o
                 where o.id = orden_id and o.estado in ('borrador', 'pendiente')));

-- "Descartar borrador" borra la orden (y antes sus renglones). Solo
-- borradores: una orden confirmada se cancela, no se borra.
create policy ordenes_compra_delete on ordenes_compra for delete to authenticated
  using (estado = 'borrador');

-- Sin tablas nuevas: no hace falta tocar PowerSync.

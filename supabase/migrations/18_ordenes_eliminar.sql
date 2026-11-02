-- Eliminar órdenes de compra: se pueden borrar las que nunca movieron stock
-- (borrador, pendiente, cancelada), con sus renglones. Las recibidas no:
-- movimientos_stock.orden_id las referencia y además son el historial de
-- compras y costos (en la lista se ocultan pasados 60 días, no se borran).
drop policy if exists ordenes_compra_delete on ordenes_compra;
create policy ordenes_compra_delete on ordenes_compra for delete to authenticated
  using (estado in ('borrador', 'pendiente', 'cancelada'));

drop policy if exists orden_compra_items_delete on orden_compra_items;
create policy orden_compra_items_delete on orden_compra_items for delete to authenticated
  using (exists (select 1 from ordenes_compra o
                 where o.id = orden_id
                   and o.estado in ('borrador', 'pendiente', 'cancelada')));

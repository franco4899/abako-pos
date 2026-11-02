/// Formatos compartidos de montos y fechas (revisión UX #11: un solo helper,
/// con punto de miles como se escribe en Argentina). Por ahora lo usa Inicio;
/// el resto de las pantallas se pasa a medida que se rediseñan.
library;

/// $24.100 · -$3.500
String fmtPesos(num n) {
  final rounded = n.round();
  final s = rounded.abs().toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write('.');
    buf.write(s[i]);
  }
  return (rounded < 0 ? '-\$' : '\$') + buf.toString();
}

/// Para lugares angostos (barras del gráfico en el celular): $190k · $1,2M.
String fmtPesosCorto(num n) {
  final a = n.abs();
  final signo = n < 0 ? '-' : '';
  if (a >= 1000000) {
    return '$signo\$${(a / 1000000).toStringAsFixed(1).replaceAll('.', ',')}M';
  }
  if (a >= 1000) return '$signo\$${(a / 1000).round()}k';
  return fmtPesos(n);
}

/// Las fechas que vuelven sincronizadas de Supabase traen "Z"
/// (`2026-11-01T14:18:11Z`), pero son la hora de reloj de Argentina: la app
/// las inserta sin zona y Postgres las toma como UTC. Toda la app muestra
/// esos campos tal cual (14:18 = 14:18 en el negocio), así que para comparar
/// contra DateTime.now() hay que leerlas como hora local con los mismos
/// campos, no convertirlas (si no, quedan 3 horas corridas).
DateTime aHoraLocal(DateTime d) => d.isUtc
    ? DateTime(d.year, d.month, d.day, d.hour, d.minute, d.second,
        d.millisecond, d.microsecond)
    : d;

DateTime fechaLocal(String iso) => aHoraLocal(DateTime.parse(iso));

/// "2026-11-01": sirve para filtrar `creado_en >= ?` en SQLite, porque las
/// fechas guardadas empiezan siempre con ese prefijo.
String isoDia(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class FormatoUtils {
  String formatNumber(Object valor) {
    final t = valor.toString();
    final partes = t.split('.');
    final entero = partes[0].replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
    return '$entero${partes.length > 1 ? '.${partes[1]}' : ''}';
  }
}

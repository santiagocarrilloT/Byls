import 'package:byls_app/utils/dinero.dart';
import 'package:byls_app/services/api_service.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

/// Reportes financieros (RF-22–27): top de categorías, gastos hormiga y
/// evolución/cumplimiento presupuestal. Todo el cálculo va en el backend
/// (`/reportes/*`); aquí solo se pinta.
class ReportesFinancierosPage extends StatefulWidget {
  const ReportesFinancierosPage({super.key});

  @override
  State<ReportesFinancierosPage> createState() =>
      _ReportesFinancierosPageState();
}

class _ReportesFinancierosPageState extends State<ReportesFinancierosPage> {
  static const List<String> _periodos = [
    'Día',
    'Semana',
    'Mes',
    'Año',
    'Todos'
  ];
  String _periodo = 'Mes';
  String _tipoTop = 'gasto';
  bool _cargando = true;
  String? _error;

  List<CategoriaTop> _topCategorias = [];
  GastoHormigaData? _hormiga;
  List<EvolucionPresupuesto> _evolucion = [];

  final _formato = NumberFormat.decimalPattern('es');

  @override
  void initState() {
    super.initState();
    _cargarTodo();
  }

  Future<void> _cargarTodo() async {
    setState(() {
      _cargando = true;
      _error = null;
    });
    // Cada bloque es independiente: si uno falla, los otros igual se muestran.
    await Future.wait([
      _cargarTop(),
      _cargarHormiga(),
      _cargarEvolucion(),
    ]);
    if (mounted) setState(() => _cargando = false);
  }

  Future<void> _cargarTop() async {
    try {
      final datos = await ApiService.get('/reportes/categorias', query: {
        'tipo': _tipoTop,
        'limite': '5',
        'periodo': _periodo,
      });
      _topCategorias = (datos as List<dynamic>)
          .map((d) => CategoriaTop.fromMap(d as Map<String, dynamic>))
          .toList();
    } catch (_) {
      _topCategorias = [];
    }
  }

  Future<void> _cargarHormiga() async {
    try {
      final datos = await ApiService.get('/reportes/gastos-hormiga',
          query: {'periodo': _periodo});
      _hormiga = GastoHormigaData.fromMap(datos as Map<String, dynamic>);
    } catch (_) {
      _hormiga = null;
    }
  }

  Future<void> _cargarEvolucion() async {
    try {
      final datos = await ApiService.get('/reportes/evolucion-presupuestal');
      _evolucion = (datos as List<dynamic>)
          .map((d) => EvolucionPresupuesto.fromMap(d as Map<String, dynamic>))
          .toList();
    } catch (e) {
      _error = 'No se pudo cargar la evolución presupuestal: $e';
      _evolucion = [];
    }
  }

  String _fmtNum(Object v) => v is String ? v : _formato.format(v);

  Color _colorDe(String? hex, int i) {
    if (hex != null) {
      final parsed = int.tryParse(hex.trim());
      if (parsed != null) return Color(parsed);
    }
    const paleta = [
      Color(0xFF2196F3),
      Color(0xFF4CAF50),
      Color(0xFFF44336),
      Color(0xFFFF9800),
      Color(0xFF9C27B0)
    ];
    return paleta[i % paleta.length];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF04242C),
      appBar: AppBar(
        backgroundColor: const Color(0xFF044454),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => context.canPop()
              ? context.pop()
              : context.go('/app_entry', extra: 1),
        ),
        title: const Text('Reportes financieros',
            style: TextStyle(color: Colors.white)),
      ),
      body: _cargando
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xFF00BFA5)))
          : RefreshIndicator(
              color: const Color(0xFF00BFA5),
              onRefresh: _cargarTodo,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _selectorPeriodo(),
                  const SizedBox(height: 16),
                  _tarjetaTop(),
                  const SizedBox(height: 16),
                  _tarjetaHormiga(),
                  const SizedBox(height: 16),
                  _tarjetaEvolucion(),
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Text(_error!,
                        style: const TextStyle(color: Colors.redAccent)),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _selectorPeriodo() {
    return Wrap(
      spacing: 8,
      children: _periodos.map((p) {
        final seleccionado = p == _periodo;
        return ChoiceChip(
          label: Text(p,
              style: TextStyle(
                  color: seleccionado ? Colors.white : Colors.white70)),
          selected: seleccionado,
          selectedColor: const Color(0xFF00BFA5),
          backgroundColor: const Color(0xFF044454),
          onSelected: (_) {
            setState(() => _periodo = p);
            _cargarTodo();
          },
        );
      }).toList(),
    );
  }

  Widget _contenedor({required String titulo, required Widget hijo}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF044454),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(titulo,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          hijo,
        ],
      ),
    );
  }

  Widget _vacio(String mensaje) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Center(
            child:
                Text(mensaje, style: const TextStyle(color: Colors.white70))),
      );

  // ---- RF-22: categorías con mayor gasto/ingreso ----
  Widget _tarjetaTop() {
    return _contenedor(
      titulo: 'Top categorías ($_periodo)',
      hijo: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              for (final tipo in ['gasto', 'ingreso'])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(tipo == 'gasto' ? 'Gastos' : 'Ingresos',
                        style: TextStyle(
                            color: _tipoTop == tipo
                                ? Colors.white
                                : Colors.white70)),
                    selected: _tipoTop == tipo,
                    selectedColor: const Color(0xFF00BFA5),
                    backgroundColor: const Color(0xFF04242C),
                    onSelected: (_) {
                      setState(() => _tipoTop = tipo);
                      _cargarTop().then((_) {
                        if (mounted) setState(() {});
                      });
                    },
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (_topCategorias.isEmpty)
            _vacio('Aún no hay datos en este periodo')
          else ...[
            SizedBox(height: 170, child: _graficaTop()),
            const SizedBox(height: 8),
            for (var i = 0; i < _topCategorias.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                          color: _colorDe(_topCategorias[i].colorCategoria, i),
                          shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(_topCategorias[i].nombre,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white)),
                    ),
                    Text(
                      '${_fmtNum(_topCategorias[i].totalExacto)} · ${_topCategorias[i].cantidad} movs.',
                      style: const TextStyle(color: Colors.white70),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _graficaTop() {
    return BarChart(
      BarChartData(
        gridData: const FlGridData(show: false),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          topTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 44,
              getTitlesWidget: (value, meta) => Text(
                _fmtNum(value),
                style: const TextStyle(color: Colors.white70, fontSize: 10),
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              getTitlesWidget: (value, meta) {
                final i = value.toInt();
                if (i < 0 || i >= _topCategorias.length)
                  return const SizedBox.shrink();
                final nombre = _topCategorias[i].nombre;
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    nombre.length > 7 ? '${nombre.substring(0, 7)}…' : nombre,
                    style: const TextStyle(color: Colors.white70, fontSize: 10),
                  ),
                );
              },
            ),
          ),
        ),
        barGroups: [
          for (var i = 0; i < _topCategorias.length; i++)
            BarChartGroupData(x: i, barRods: [
              BarChartRodData(
                toY: _topCategorias[i].total,
                color: _colorDe(_topCategorias[i].colorCategoria, i),
                width: 20,
                borderRadius: BorderRadius.circular(4),
              ),
            ]),
        ],
      ),
    );
  }

  // ---- RF-23: gastos hormiga ----
  Widget _tarjetaHormiga() {
    final h = _hormiga;
    return _contenedor(
      titulo: 'Gastos hormiga ($_periodo)',
      hijo: h == null
          ? _vacio('Aún no hay datos en este periodo')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    const Icon(Icons.pest_control_outlined,
                        color: Color(0xFFFF9800)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${_fmtNum(h.totalAcumuladoExacto)} ${h.moneda}',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Total acumulado · umbral ${_fmtNum(h.umbralExacto)} · mínimo ${h.frecuenciaMinima} veces',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 10),
                if (h.detalle.isEmpty)
                  const Text(
                      'Ningún gasto pequeño se repite lo suficiente en este periodo.',
                      style: TextStyle(color: Colors.white70))
                else
                  for (final d in h.detalle)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.coffee_outlined,
                          color: Color(0xFFFF9800)),
                      title: Text(d.concepto,
                          style: const TextStyle(color: Colors.white)),
                      subtitle: Text(
                        '${d.veces} veces · promedio ${_fmtNum(d.promedioExacto)} · último ${DateFormat('dd/MM/yyyy').format(d.ultimo)}',
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 12),
                      ),
                      trailing: Text('${_fmtNum(d.totalExacto)} ${h.moneda}',
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold)),
                    ),
              ],
            ),
    );
  }

  // ---- RF-25/26: evolución y cumplimiento presupuestal ----
  Widget _tarjetaEvolucion() {
    return _contenedor(
      titulo: 'Evolución presupuestal',
      hijo: _evolucion.isEmpty
          ? _vacio('Aún no tienes presupuestos registrados')
          : Column(
              children: [
                for (final e in _evolucion) _itemEvolucion(e),
              ],
            ),
    );
  }

  Widget _itemEvolucion(EvolucionPresupuesto e) {
    final cumplimiento = e.limiteTotal > 0 ? e.gastado / e.limiteTotal : 0.0;
    final (IconData icono, Color color, String etiqueta) =
        switch (e.tendencia) {
      'mejora' => (Icons.trending_down, const Color(0xFF4CAF50), 'Mejora'),
      'desmejora' => (Icons.trending_up, const Color(0xFFF44336), 'Desmejora'),
      _ => (Icons.remove, Colors.white70, 'Igual'),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(e.nombre,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.bold)),
              ),
              Icon(icono, size: 18, color: color),
              const SizedBox(width: 4),
              Text(etiqueta, style: TextStyle(color: color, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            '${DateFormat('dd/MM/yyyy').format(e.periodoInicio)} – ${DateFormat('dd/MM/yyyy').format(e.periodoFin)}',
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: cumplimiento.clamp(0.0, 1.0),
              minHeight: 8,
              backgroundColor: const Color(0xFF04242C),
              color: cumplimiento > 1
                  ? const Color(0xFFF44336)
                  : const Color(0xFF00BFA5),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${_fmtNum(e.gastadoExacto)} de ${_fmtNum(e.limiteTotalExacto)} (${(cumplimiento * 100).toStringAsFixed(0)}%)'
            '${e.categoriasExcedidas > 0 ? ' · ${e.categoriasExcedidas} excedida(s)' : ''}',
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

/// Fila de GET /reportes/categorias (RF-22).
class CategoriaTop {
  final String nombre;
  final String? colorCategoria;
  final String totalExacto;
  double get total => Dinero.visual(totalExacto);
  final int cantidad;

  CategoriaTop({
    required this.nombre,
    this.colorCategoria,
    required Object total,
    required this.cantidad,
  }) : totalExacto = Dinero.lectura(total);

  factory CategoriaTop.fromMap(Map<String, dynamic> map) => CategoriaTop(
        nombre: map['nombre_categoria']?.toString() ?? 'Sin categoría',
        colorCategoria: map['color_categoria']?.toString(),
        total: map['total'],
        cantidad: (map['cantidad'] as num?)?.toInt() ?? 0,
      );
}

/// Respuesta de GET /reportes/gastos-hormiga (RF-23).
class GastoHormigaData {
  final String umbralExacto;
  double get umbral => Dinero.visual(umbralExacto);
  final int frecuenciaMinima;
  final String moneda;
  final String totalAcumuladoExacto;
  double get totalAcumulado => Dinero.visual(totalAcumuladoExacto);
  final List<GastoHormigaDetalle> detalle;

  GastoHormigaData({
    required Object umbral,
    required this.frecuenciaMinima,
    required this.moneda,
    required Object totalAcumulado,
    required this.detalle,
  }) : umbralExacto = Dinero.lectura(umbral), totalAcumuladoExacto = Dinero.lectura(totalAcumulado);

  factory GastoHormigaData.fromMap(Map<String, dynamic> map) =>
      GastoHormigaData(
        umbral: map['umbral'],
        frecuenciaMinima: (map['frecuencia_minima'] as num?)?.toInt() ?? 0,
        moneda: map['moneda']?.toString() ?? '',
        totalAcumulado: map['total_acumulado'],
        detalle: ((map['detalle'] as List<dynamic>?) ?? const [])
            .map((d) => GastoHormigaDetalle.fromMap(d as Map<String, dynamic>))
            .toList(),
      );
}

class GastoHormigaDetalle {
  final String concepto;
  final String totalExacto;
  double get total => Dinero.visual(totalExacto);
  final int veces;
  final String promedioExacto;
  double get promedio => Dinero.visual(promedioExacto);
  final DateTime ultimo;

  GastoHormigaDetalle({
    required this.concepto,
    required Object total,
    required this.veces,
    required Object promedio,
    required this.ultimo,
  }) : totalExacto = Dinero.lectura(total), promedioExacto = Dinero.lectura(promedio);

  factory GastoHormigaDetalle.fromMap(Map<String, dynamic> map) =>
      GastoHormigaDetalle(
        concepto: map['concepto']?.toString() ?? 'Gasto',
        total: map['total'],
        veces: (map['veces'] as num?)?.toInt() ?? 0,
        promedio: map['promedio'],
        ultimo: map['ultimo'] == null
            ? DateTime.now()
            : DateTime.parse(map['ultimo'].toString()).toLocal(),
      );
}

/// Fila de GET /reportes/evolucion-presupuestal (RF-25/26).
class EvolucionPresupuesto {
  final String nombre;
  final DateTime periodoInicio;
  final DateTime periodoFin;
  final String gastadoExacto;
  double get gastado => Dinero.visual(gastadoExacto);
  final String limiteTotalExacto;
  double get limiteTotal => Dinero.visual(limiteTotalExacto);
  final String tendencia;
  final int categoriasExcedidas;

  EvolucionPresupuesto({
    required this.nombre,
    required this.periodoInicio,
    required this.periodoFin,
    required Object gastado,
    required Object limiteTotal,
    required this.tendencia,
    required this.categoriasExcedidas,
  }) : gastadoExacto = Dinero.lectura(gastado), limiteTotalExacto = Dinero.lectura(limiteTotal);

  factory EvolucionPresupuesto.fromMap(Map<String, dynamic> map) {
    DateTime fecha(String clave) => map[clave] == null
        ? DateTime.now()
        : DateTime.parse(map[clave].toString()).toLocal();
    return EvolucionPresupuesto(
      nombre: map['nombre']?.toString() ?? 'Presupuesto',
      periodoInicio: fecha('periodo_inicio'),
      periodoFin: fecha('periodo_fin'),
      gastado: map['gastado'],
      limiteTotal: map['limite_total'],
      tendencia: map['tendencia']?.toString() ?? 'igual',
      categoriasExcedidas: (map['categorias_excedidas'] as num?)?.toInt() ?? 0,
    );
  }
}

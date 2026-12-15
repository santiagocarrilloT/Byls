import 'package:byls_app/utils/envio_formulario.dart';
import 'package:byls_app/utils/dinero.dart';
import 'package:byls_app/controllers/presupuesto_controller.dart';
import 'package:byls_app/models/categorias_usuario.dart';
import 'package:byls_app/models/presupuesto_model.dart';
import 'package:byls_app/services/api_service.dart';
import 'package:byls_app/utils/importe_formulario.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

/// Crear/editar presupuesto (RF-16/17). El backend evalúa al guardar, así
/// que tras crear/editar la respuesta ya trae gastado y estados calculados.
class PresupuestoForm extends StatefulWidget {
  final PresupuestoModel? presupuesto;

  const PresupuestoForm({super.key, this.presupuesto});

  @override
  State<PresupuestoForm> createState() => _PresupuestoFormState();
}

class _CategoriaFila {
  String? categoriaId;
  final TextEditingController limiteCtrl = TextEditingController();
  _CategoriaFila({this.categoriaId, String? limiteInicial}) {
    if (limiteInicial != null) limiteCtrl.text = limiteInicial;
  }
}

class _PresupuestoFormState extends State<PresupuestoForm> {
  final _envio = EnvioFormulario();
  static const List<String> _monedas = [
    'COP',
    'USD',
    'EUR',
    'GBP',
    'CAD',
    'PLN'
  ];
  static const List<String> _tipos = ['semanal', 'mensual', 'personalizado'];

  final PresupuestoController _controller = PresupuestoController();
  final _formKey = GlobalKey<FormState>();
  final _nombreCtrl = TextEditingController();
  final _ingresoCtrl = TextEditingController();
  final List<_CategoriaFila> _filas = [];

  List<CategoriasusuarioModel> _categorias = [];
  String _tipoPeriodo = 'mensual';
  String _moneda = 'COP';
  DateTime _inicio = DateTime.now();
  DateTime _fin = DateTime.now().add(const Duration(days: 30));
  bool _cargando = true;
  bool _guardando = false;
  String? _errorCarga;

  bool get _editando => widget.presupuesto != null;

  @override
  void initState() {
    super.initState();
    final p = widget.presupuesto;
    if (p != null) {
      _nombreCtrl.text = p.nombre;
      _ingresoCtrl.text = p.ingresoPeriodoExacto;
      _tipoPeriodo = p.tipoPeriodo;
      _moneda = p.moneda;
      _inicio = p.periodoInicio;
      _fin = p.periodoFin;
      for (final c in p.categorias) {
        _filas.add(_CategoriaFila(
          categoriaId: c.categoriaId,
          limiteInicial: c.limiteExacto,
        ));
      }
    } else {
      _inicio = DateTime(_inicio.year, _inicio.month, _inicio.day);
      _fin = _finDeTipo(_tipoPeriodo, _inicio);
      _filas.add(_CategoriaFila());
    }
    _cargar();
  }

  @override
  void dispose() {
    _nombreCtrl.dispose();
    _ingresoCtrl.dispose();
    for (final f in _filas) {
      f.limiteCtrl.dispose();
    }
    super.dispose();
  }

  /// Fin "natural" según el tipo: el backend solo exige fin > inicio.
  DateTime _finDeTipo(String tipo, DateTime inicio) {
    switch (tipo) {
      case 'semanal':
        return inicio.add(const Duration(days: 6));
      case 'mensual':
        // Mismo día del mes siguiente, menos un día (1 ene -> 31 ene).
        return DateTime(inicio.year, inicio.month + 1, inicio.day)
            .subtract(const Duration(days: 1));
      default:
        return inicio.add(const Duration(days: 30));
    }
  }

  Future<void> _cargar() async {
    try {
      final cats = await CategoriasusuarioModel.getCategoriasPorTipo('gasto');
      if (mounted) setState(() => _categorias = cats);
      if (!_editando) {
        try {
          final prefs = await ApiService.get('/preferencias');
          final moneda =
              (prefs as Map<String, dynamic>)['moneda_principal']?.toString();
          if (mounted && moneda != null && moneda.isNotEmpty) {
            setState(() => _moneda = moneda.toUpperCase());
          }
        } catch (_) {
          // La moneda por defecto ya cubre el caso sin preferencias/red.
        }
      }
    } catch (e) {
      if (mounted)
        setState(
            () => _errorCarga = 'No se pudieron cargar las categorías: $e');
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  String? _parseMonto(String texto) => ImporteFormulario.interpretarExacto(texto);

  Future<void> _elegirFecha(bool esInicio) async {
    final actual = esInicio ? _inicio : _fin;
    final elegida = await showDatePicker(
      context: context,
      initialDate: actual,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (elegida == null || !mounted) return;
    setState(() {
      if (esInicio) {
        _inicio = elegida;
        if (_tipoPeriodo != 'personalizado')
          _fin = _finDeTipo(_tipoPeriodo, _inicio);
      } else {
        _fin = elegida;
      }
    });
  }

  String? _validar() {
    if (_nombreCtrl.text.trim().isEmpty)
      return 'Escribe un nombre para el presupuesto';
    final ingreso = _parseMonto(_ingresoCtrl.text);
    if (ingreso == null || Dinero.comparar(ingreso, '0') <= 0)
      return 'Escribe el ingreso del periodo (mayor que 0)';
    if (!_fin.isAfter(_inicio))
      return 'La fecha fin debe ser posterior a la fecha inicio';
    if (_filas.isEmpty) return 'Agrega al menos una categoría con su límite';
    final vistos = <String>{};
    for (final fila in _filas) {
      if (fila.categoriaId == null)
        return 'Selecciona una categoría en cada fila';
      if (!vistos.add(fila.categoriaId!)) return 'Hay categorías repetidas';
      final limite = _parseMonto(fila.limiteCtrl.text);
      if (limite == null || Dinero.comparar(limite, '0') <= 0)
        return 'Cada límite debe ser mayor que 0';
    }
    return null;
  }

  Future<void> _guardar() async {
    if (!_formKey.currentState!.validate()) return;
    final problema = _validar();
    if (problema != null) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(problema), backgroundColor: Colors.red));
      return;
    }
    final ingreso = _parseMonto(_ingresoCtrl.text)!;
    final categorias = _filas.map((f) {
      // El backend re-resuelve el nombre desde la BD a partir del id, así que
      // si la categoría no está en la lista cargada basta el placeholder.
      String nombre = 'Categoría';
      for (final c in _categorias) {
        if (c.idCategoria == f.categoriaId) nombre = c.nombreCategoria;
      }
      return CategoriaPresupuesto(
        categoriaId: f.categoriaId!,
        nombreCategoria: nombre,
        limite: _parseMonto(f.limiteCtrl.text)!,
      );
    }).toList();

    final presupuesto = PresupuestoModel(
      id: widget.presupuesto?.id ?? '',
      nombre: _nombreCtrl.text.trim(),
      tipoPeriodo: _tipoPeriodo,
      periodoInicio: _inicio,
      periodoFin: DateTime(_fin.year, _fin.month, _fin.day, 23, 59, 59, 999),
      moneda: _moneda,
      ingresoPeriodo: ingreso,
      disponibleParaGastar: ingreso,
      gastadoPeriodoAnterior: 0,
      tendencia: 'igual',
      categorias: categorias,
    );

    setState(() => _guardando = true);
    try {
      if (_editando) {
        if (!await _envio.guardar(() async { await _controller.actualizar(widget.presupuesto!.id, presupuesto,
            original: widget.presupuesto); })) return;
      if (!mounted) return;
      } else {
        if (!await _envio.guardar(() async { await _controller.crear(presupuesto, idLocal: _envio.id); })) return;
      if (!mounted) return;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:
            Text(_editando ? 'Presupuesto actualizado' : 'Presupuesto creado'),
        backgroundColor: Colors.green,
      ));
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/presupuestos');
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Error al guardar el presupuesto: $e'),
        backgroundColor: Colors.red,
      ));
    } finally {
      if (mounted) setState(() => _guardando = false);
    }
  }

  InputDecoration _decoracion(String etiqueta, IconData icono) {
    return InputDecoration(
      labelText: etiqueta,
      labelStyle: const TextStyle(color: Color(0xFF00BFA5)),
      prefixIcon: Icon(icono, color: const Color(0xFF00BFA5)),
      filled: true,
      fillColor: const Color(0xFF044454),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: const BorderSide(color: Color(0xFF00BFA5)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: const BorderSide(color: Color(0xFF00BFA5)),
      ),
    );
  }

  Widget _campoFecha(String etiqueta, DateTime fecha, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: InputDecorator(
        decoration: _decoracion(etiqueta, Icons.calendar_today_outlined),
        child: Text(
          DateFormat('dd/MM/yyyy').format(fecha),
          style: const TextStyle(color: Colors.white),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final monedas =
        _monedas.contains(_moneda) ? _monedas : [_moneda, ..._monedas];
    return Scaffold(
      backgroundColor: const Color(0xFF04242C),
      appBar: AppBar(
        backgroundColor: const Color(0xFF044454),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () =>
              context.canPop() ? context.pop() : context.go('/presupuestos'),
        ),
        title: Text(_editando ? 'Editar presupuesto' : 'Nuevo presupuesto',
            style: const TextStyle(color: Colors.white)),
      ),
      body: _cargando
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xFF00BFA5)))
          : Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  if (_errorCarga != null) ...[
                    Text(_errorCarga!,
                        style: const TextStyle(color: Colors.redAccent)),
                    const SizedBox(height: 12),
                  ],
                  TextFormField(
                    controller: _nombreCtrl,
                    style: const TextStyle(color: Colors.white),
                    decoration: _decoracion(
                        'Nombre', Icons.account_balance_wallet_outlined),
                    validator: (_) => _nombreCtrl.text.trim().isEmpty
                        ? 'Escribe un nombre'
                        : null,
                  ),
                  const SizedBox(height: 18),
                  const Text('Periodo',
                      style: TextStyle(color: Colors.white70, fontSize: 13)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: _tipos.map((t) {
                      final sel = t == _tipoPeriodo;
                      return ChoiceChip(
                        label: Text(t[0].toUpperCase() + t.substring(1),
                            style: TextStyle(
                                color: sel ? Colors.white : Colors.white70)),
                        selected: sel,
                        selectedColor: const Color(0xFF00BFA5),
                        backgroundColor: const Color(0xFF044454),
                        onSelected: (_) => setState(() {
                          _tipoPeriodo = t;
                          if (t != 'personalizado')
                            _fin = _finDeTipo(t, _inicio);
                        }),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                          child: _campoFecha(
                              'Inicio', _inicio, () => _elegirFecha(true))),
                      const SizedBox(width: 12),
                      Expanded(
                          child: _campoFecha(
                              'Fin', _fin, () => _elegirFecha(false))),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextFormField(
                          controller: _ingresoCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          style: const TextStyle(color: Colors.white),
                          decoration: _decoracion('Ingreso del periodo',
                                  Icons.attach_money_outlined)
                              .copyWith(helperText: ImporteFormulario.ayuda,
                                  helperMaxLines: 3),
                          validator: (_) {
                            final v = _parseMonto(_ingresoCtrl.text);
                            return (v == null || Dinero.comparar(v, '0') <= 0) ? 'Mayor que 0' : null;
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: DropdownButtonFormField<String>(
                          value: _moneda,
                          dropdownColor: const Color(0xFF04242C),
                          style: const TextStyle(color: Colors.white),
                          decoration: _decoracion(
                              'Moneda', Icons.currency_exchange_outlined),
                          items: monedas
                              .map((m) =>
                                  DropdownMenuItem(value: m, child: Text(m)))
                              .toList(),
                          onChanged: (v) =>
                              setState(() => _moneda = v ?? _moneda),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  const Text('Límites por categoría',
                      style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 16)),
                  const SizedBox(height: 10),
                  for (var i = 0; i < _filas.length; i++) _filaCategoria(i),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () =>
                          setState(() => _filas.add(_CategoriaFila())),
                      icon: const Icon(Icons.add_circle_outline,
                          color: Color(0xFF00BFA5)),
                      label: const Text('Agregar categoría',
                          style: TextStyle(color: Color(0xFF00BFA5))),
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    height: 50,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF044454),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16)),
                      ),
                      onPressed: _guardando ? null : _guardar,
                      child: _guardando
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Color(0xFF00BFA5)),
                            )
                          : Text(
                              _editando
                                  ? 'Guardar cambios'
                                  : 'Crear presupuesto',
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 16)),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _filaCategoria(int i) {
    final fila = _filas[i];
    // En edición, la categoría guardada puede no venir en la lista cargada
    // (p. ej. si el GET falló); se conserva como opción para no perder el id.
    final opciones =
        _categorias.map((c) => (c.idCategoria, c.nombreCategoria)).toList();
    if (fila.categoriaId != null &&
        !opciones.any((o) => o.$1 == fila.categoriaId)) {
      final previa = _filas[i];
      opciones.insert(0, (fila.categoriaId!, 'Categoría guardada'));
      fila.categoriaId = previa.categoriaId;
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 3,
            child: DropdownButtonFormField<String>(
              value: fila.categoriaId,
              dropdownColor: const Color(0xFF04242C),
              style: const TextStyle(color: Colors.white),
              decoration: _decoracion('Categoría', Icons.category_outlined),
              hint: const Text('Seleccionar',
                  style: TextStyle(color: Colors.white54)),
              items: opciones
                  .map((o) => DropdownMenuItem(value: o.$1, child: Text(o.$2)))
                  .toList(),
              onChanged: (v) => setState(() => fila.categoriaId = v),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: TextFormField(
              controller: fila.limiteCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(color: Colors.white),
              decoration: _decoracion('Límite', Icons.flag_outlined)
                  .copyWith(helperText: ImporteFormulario.ayuda,
                      helperMaxLines: 3),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
            tooltip: 'Quitar',
            onPressed: _filas.length <= 1
                ? null
                : () => setState(() {
                      fila.limiteCtrl.dispose();
                      _filas.removeAt(i);
                    }),
          ),
        ],
      ),
    );
  }
}

import 'package:byls_app/utils/dinero.dart';
import 'package:byls_app/controllers/auth_controller.dart';
import 'package:byls_app/models/cuenta_model.dart';
import 'package:byls_app/models/totalCuentas_model.dart';
import 'package:byls_app/services/api_service.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

class ReportsUser extends StatefulWidget {
  const ReportsUser({super.key});

  @override
  State<ReportsUser> createState() => _ReportsUserState();
}

class _ReportsUserState extends State<ReportsUser> {
  double widthPantalla = 0.0;
  double heightPantalla = 0.0;

  List<SaldoFecha> saldosPositivos = [];
  List<SaldoFecha> saldosNegativos = [];

  // Resumen del periodo desde GET /reportes/resumen (montos en monto_base,
  // es decir en la moneda principal). Reemplaza la suma que antes se hacía
  // en Dart mezclando monedas de cuentas distintas.
  ResumenReporte? resumen;
  String monedaBase = '';
  // Pastel real por cuenta (GET /reportes/por-cuenta, RF-24).
  List<CuentaReporte> cuentasReporte = [];

  static const List<Color> _coloresCuentas = [
    Color(0xFF2196F3),
    Color(0xFF4CAF50),
    Color(0xFFF44336),
    Color(0xFFFF9800),
    Color(0xFF9C27B0),
    Color(0xFF00BCD4),
    Color(0xFFE91E63),
  ];

  bool habilitarSaldoPos = false;
  List<double> saldoCuentasPositivo = [
    /* 0.0 , 0.0 , 12000, 23000, 0.0, 314000 */
  ];
  List<double> saldoCuentasNegativo = [];
  List<DateTime> fechasPositivo = [
    /* DateTime.now().subtract(const Duration(days: 5)),
    DateTime.now().subtract(const Duration(days: 4)),
    DateTime.now().subtract(const Duration(days: 3)),
    DateTime.now().subtract(const Duration(days: 2)),
    DateTime.now().subtract(const Duration(days: 1)),*/
  ];
  List<DateTime> fechasNegativo = [
    /* DateTime.now().subtract(const Duration(days: 1)), */
  ];
  String? fechaResumen = 'Mes';
  DateTime now = DateTime.now();
  DateTime rangoFechas = DateTime.now();

  @override
  void initState() {
    super.initState();
    fetchTotalCuentas();

    final periodo = fechaResumen ?? 'Mes';
    fetchResumen(periodo);
    fetchPorCuenta(periodo);
    fetchMonedaBase();
    rangoFechasResumen();
  }

  Future<void> fetchTotalCuentas() async {
    final authService = Provider.of<AuthController>(context, listen: false);
    final userId = authService.currentUser?.id;
    final cuentasUsuario = await CuentaModel.saldoTotalUsuario(userId!);
    setState(() {
      for (var cuenta in cuentasUsuario) {
        if (cuenta['total'] as double >= 0) {
          saldosPositivos.add(SaldoFecha(
              cuenta['total'] as double, cuenta['fecha'] as DateTime));
        } else {
          saldosNegativos.add(SaldoFecha(
              cuenta['total'] as double, cuenta['fecha'] as DateTime));
        }
      }
      // Ordenar las listas por fecha
      saldosPositivos.sort((a, b) => a.fecha.compareTo(b.fecha));
      saldosNegativos.sort((a, b) => a.fecha.compareTo(b.fecha));

      // Extraer las listas de saldos y fechas ordenadas
      setState(() {
        saldoCuentasPositivo = saldosPositivos.map((sf) => sf.saldo).toList();
        fechasPositivo = saldosPositivos.map((sf) => sf.fecha).toList();
        saldoCuentasNegativo = saldosNegativos.map((sf) => sf.saldo).toList();
        fechasNegativo = saldosNegativos.map((sf) => sf.fecha).toList();
      });
    });
  }

  // Resumen del periodo calculado en el backend (RF-24): ingresos, gastos y
  // balance ya convertidos a la moneda principal (monto_base).
  Future<void> fetchResumen(String periodo) async {
    try {
      final datos = await ApiService.get('/reportes/resumen',
          query: {'periodo': periodo});
      if (!mounted) return;
      setState(() {
        resumen = ResumenReporte.fromMap(datos as Map<String, dynamic>);
      });
    } catch (e) {
      print('Error fetching resumen: $e');
    }
  }

  // /reportes/resumen no incluye la moneda: se toma de las preferencias para
  // etiquetar los montos (que vienen en la moneda principal).
  Future<void> fetchMonedaBase() async {
    try {
      final datos = await ApiService.get('/preferencias');
      final moneda =
          (datos as Map<String, dynamic>)['moneda_principal']?.toString();
      if (mounted && moneda != null && moneda.isNotEmpty) {
        setState(() => monedaBase = moneda);
      }
    } catch (e) {
      print('Error fetching moneda principal: $e');
    }
  }

  // Resumen por cuenta que alimenta el pastel real (RF-24). Los montos vienen
  // en la moneda principal (monto_base) junto con moneda_base.
  Future<void> fetchPorCuenta(String periodo) async {
    try {
      final datos = await ApiService.get('/reportes/por-cuenta',
          query: {'periodo': periodo});
      if (!mounted) return;
      setState(() {
        cuentasReporte = (datos as List<dynamic>)
            .map((d) => CuentaReporte.fromMap(d as Map<String, dynamic>))
            .toList();
      });
    } catch (e) {
      print('Error fetching reportes por cuenta: $e');
    }
  }

  void rangoFechasResumen() {
    switch (fechaResumen) {
      case 'Día':
        setState(() {
          rangoFechas = DateTime(now.year, now.month, now.day);
        });
        break;
      case 'Semana':
        setState(() {
          rangoFechas = now.subtract(Duration(days: now.weekday - 1));
        });
        break;
      case 'Mes':
        setState(() {
          rangoFechas = DateTime(now.year, now.month, 1);
        });
        break;
      case 'Año':
        setState(() {
          rangoFechas = DateTime(now.year, 1, 1);
        });
        break;
      default:
        throw ArgumentError('Periodo no válido');
    }
  }

  @override
  Widget build(BuildContext context) {
    widthPantalla = MediaQuery.of(context).size.width;
    return Scaffold(
      backgroundColor: const Color(0xFF04242C),
      appBar: AppBar(
        backgroundColor: const Color(0xFF044454),
        title: const Text('Reportes', style: TextStyle(color: Colors.white)),
        actions: [
          IconButton(
            icon:
                const Icon(Icons.account_balance_outlined, color: Colors.white),
            tooltip: 'Reportes financieros',
            onPressed: () => context.push('/reportesFinancieros'),
          ),
        ],
      ),
      body: SingleChildScrollView(
        child: Builder(builder: (context) {
          return Stack(
            children: [
              Container(
                alignment: Alignment.center,
                child: Column(
                  children: [
                    const SizedBox(
                      height: 20,
                    ),
                    // Resumen (Grafica Pastel)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: Stack(
                        children: [
                          Container(
                            width: widthPantalla * 0.9,
                            height: 190,
                            color: const Color(0xFF044454),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.start,
                              children: [
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const SizedBox(
                                      height: 18,
                                    ),
                                    Padding(
                                      padding:
                                          const EdgeInsets.only(left: 10.0),
                                      child: Text(
                                        '$fechaResumen Actual',
                                        style: const TextStyle(
                                          fontSize: 16,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(
                                      height: 10,
                                    ),
                                    Padding(
                                      //Centrar el padding verticalmente
                                      padding:
                                          const EdgeInsets.only(left: 10.0),
                                      child: SizedBox(
                                        width: 100,
                                        height: 100,
                                        child: resumen == null
                                            ? const Text('Aún no hay datos')
                                            : _buildPieChart([
                                                resumen!.ingresos,
                                                resumen!.gastos
                                              ]),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(
                                  width: 10,
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const SizedBox(
                                      height: 45,
                                    ),
                                    const Padding(
                                        padding: EdgeInsets.only(right: 11.0),
                                        child: Text(
                                          'Ingreso:',
                                          style: TextStyle(color: Colors.green),
                                        )),
                                    const Padding(
                                      padding: EdgeInsets.only(right: 11.0),
                                      child: Text(
                                        'Egreso:',
                                        style: TextStyle(color: Colors.red),
                                      ),
                                    ),
                                    Padding(
                                      padding:
                                          const EdgeInsets.only(right: 11.0),
                                      child: Text(
                                        resumen == null
                                            ? 'Aún no hay datos'
                                            : 'Total:',
                                        style: (resumen?.balance ?? 0) >= 0
                                            ? const TextStyle(
                                                color: Colors.green)
                                            : const TextStyle(
                                                color: Colors.red),
                                      ),
                                    ),
                                  ],
                                ),
                                Expanded(
                                  child:
                                      Container(), // Ocupa el espacio restante
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const SizedBox(
                                      height: 45,
                                    ),
                                    Padding(
                                      padding:
                                          const EdgeInsets.only(right: 11.0),
                                      child: Text(
                                        resumen == null
                                            ? '-'
                                            : '\$${resumen!.ingresosExacto} $monedaBase',
                                        style: const TextStyle(
                                            color: Colors.green),
                                      ),
                                    ),
                                    Padding(
                                      padding:
                                          const EdgeInsets.only(right: 11.0),
                                      child: Text(
                                        resumen == null
                                            ? '-'
                                            : '\$-${resumen!.gastosExacto} $monedaBase',
                                        style:
                                            const TextStyle(color: Colors.red),
                                      ),
                                    ),
                                    Padding(
                                      padding:
                                          const EdgeInsets.only(right: 11.0),
                                      child: Text(
                                        resumen == null
                                            ? '-'
                                            : '\$${resumen!.balanceExacto} $monedaBase',
                                        style: (resumen?.balance ?? 0) >= 0
                                            ? const TextStyle(
                                                color: Colors.green)
                                            : const TextStyle(
                                                color: Colors.red),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          //Título de la gráfica
                          Container(
                            width: widthPantalla * 0.9,
                            height: 30,
                            alignment: Alignment.center,
                            child: const Text(
                              'Resumen Transacciones',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                              ),
                            ),
                          ),

                          // Ícono en la esquina superior derecha
                          Positioned(
                            top: 28,
                            right: 10,
                            child: IconButton(
                              onPressed: () {
                                showValidateOTPResumen(context);
                              },
                              icon: const Icon(
                                Icons.menu_rounded,
                                color: Colors.white,
                              ),
                              constraints: const BoxConstraints(),
                              padding: EdgeInsets.zero,
                              splashRadius: 20,
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(
                      height: 20,
                    ),

                    //Balance (Grafica de Línea)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: Stack(
                        children: [
                          Container(
                            width: widthPantalla * 0.9,
                            height: 230,
                            color: const Color(0xFF044454),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.start,
                              children: [
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const SizedBox(
                                      height: 36,
                                    ),
                                    Padding(
                                      padding:
                                          const EdgeInsets.only(left: 10.0),
                                      child: habilitarSaldoPos
                                          ? const Text(
                                              'Balance Cuentas Positivo',
                                              style: TextStyle(
                                                fontSize: 16,
                                                color: Colors.white,
                                              ),
                                            )
                                          : const Text(
                                              'Balance Cuentas Negativo',
                                              style: TextStyle(
                                                fontSize: 16,
                                                color: Colors.white,
                                              ),
                                            ),
                                    ),
                                  ],
                                ),

                                const SizedBox(
                                  height: 28,
                                ),

                                // Gráfica de líneas
                                habilitarSaldoPos
                                    ? Center(
                                        child: SizedBox(
                                          width: widthPantalla * 0.8,
                                          height: 125,
                                          child: saldoCuentasPositivo.isEmpty ||
                                                  saldoCuentasPositivo.length ==
                                                      1
                                              ? const Center(
                                                  child: Text(
                                                    'Aún no hay datos',
                                                    style: TextStyle(
                                                        color: Colors.white,
                                                        fontSize: 20),
                                                  ),
                                                )
                                              : _buildLineChart(
                                                  fechasPositivo.reversed
                                                      .toList(),
                                                  saldoCuentasPositivo),
                                        ),
                                      )
                                    : Center(
                                        child: SizedBox(
                                          width: widthPantalla * 0.8,
                                          height: 125,
                                          child: saldoCuentasNegativo.isEmpty ||
                                                  saldoCuentasNegativo.length ==
                                                      1
                                              ? const Center(
                                                  child: Text(
                                                    'No hay balance negativo',
                                                    style: TextStyle(
                                                        color: Colors.white,
                                                        fontSize: 20),
                                                  ),
                                                )
                                              : _buildLineChart(fechasNegativo,
                                                  saldoCuentasNegativo),
                                        ),
                                      )
                              ],
                            ),
                          ),
                          //Título de la gráfica
                          Container(
                            width: widthPantalla * 0.9,
                            height: 32,
                            alignment: Alignment.center,
                            child: const Text(
                              'Balance',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                              ),
                            ),
                          ),

                          // Ícono en la esquina superior derecha
                          Positioned(
                            top: 25,
                            right: 10,
                            child: IconButton(
                              onPressed: () {
                                showValidateOTPBalance(
                                    context, habilitarSaldoPos ? 'Pos' : 'Neg');
                              },
                              icon: const Icon(
                                Icons.menu_rounded,
                                color: Colors.white,
                              ),
                              constraints: const BoxConstraints(),
                              padding: EdgeInsets.zero,
                              splashRadius: 20,
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(
                      height: 20,
                    ),

                    //Transacciones por cuenta (Gráfica de Pastel real, RF-24)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        width: widthPantalla * 0.9,
                        height: 200,
                        color: const Color(0xFF044454),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment
                              .start, // Alineación vertical general
                          children: [
                            // Título de la gráfica
                            const Padding(
                              padding: EdgeInsets.only(
                                  top:
                                      5.0), // Espaciado superior para el título
                              child: Text(
                                'Resumen transacciones por cuenta',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                ),
                              ),
                            ),
                            Expanded(
                              child: cuentasReporte.isEmpty
                                  ? const Center(
                                      child: Text(
                                        'Aún no hay datos',
                                        style: TextStyle(color: Colors.white),
                                      ),
                                    )
                                  : _buildPorCuenta(),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              )
            ],
          );
        }),
      ),
    );
  }

  //Función para construir la gráfica de líneas
  Widget _buildLineChart(List<DateTime> fechas, List<double> saldoCuentas) {
    if (fechas.isEmpty) return const Center(child: Text('Histórico patrimonial no verificable; consulta el resumen de movimientos.', style: TextStyle(color: Colors.white)));
    int ind = -1;
    return LineChart(
      LineChartData(
        // Configuración de los ejes
        gridData: const FlGridData(show: true),
        titlesData: FlTitlesData(
          rightTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          topTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              getTitlesWidget: (value, meta) {
                int index = value.toInt();
                if (index >= 0 && index < fechas.length && index != ind) {
                  ind = index;
                  // Asegúrate de no exceder el límite
                  return Text(
                    DateFormat('MM/dd').format(fechas[index]),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                    ),
                  );
                }
                return Container();
              },
            ),
          ),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              interval: 1000000,
              showTitles: true,
              reservedSize: 70,
              getTitlesWidget: (value, meta) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8.0),
                  child: Text(
                    "\$${value.toInt()}",
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        borderData: FlBorderData(
          show: true,
          border: const Border(
            left: BorderSide(color: Colors.white),
            bottom: BorderSide(color: Colors.white),
          ),
        ),
        // Límites del gráfico
        minX: 0,
        maxX: fechas.length.toDouble(),

        minY: habilitarSaldoPos
            ? 0
            : saldoCuentas.reduce((a, b) => a < b ? a : b) - 500,

        maxY: habilitarSaldoPos
            ? saldoCuentas.reduce((a, b) => a > b ? a : b) + 500
            : saldoCuentas.reduce((a, b) => a > b ? a : b) + 500,
        // Datos de la gráfica
        lineBarsData: [
          LineChartBarData(
            spots: List.generate(fechas.length, (index) {
              // Convertimos las fechas en índices del eje X
              return FlSpot(index.toDouble(), saldoCuentas[index]);
            }),
            isCurved: true,
            gradient: habilitarSaldoPos
                ? const LinearGradient(colors: [Colors.blue, Colors.purple])
                : const LinearGradient(colors: [Colors.red, Colors.purple]),
            belowBarData: BarAreaData(
              show: true,
              gradient: habilitarSaldoPos
                  ? LinearGradient(
                      colors: [
                        Colors.blue.withOpacity(0.3),
                        Colors.purple.withOpacity(0.1),
                      ],
                    )
                  : LinearGradient(
                      colors: [
                        Colors.red.withOpacity(0.3),
                        Colors.purple.withOpacity(0.1),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }

//Función para mostrar un diálogo de confirmación para cambiar las fechas de la gráfica
  showValidateOTPBalance(BuildContext context, String tipoBalance) {
    Widget cancelButton = ElevatedButton(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.all<Color>(Colors.red),
        shape: WidgetStateProperty.all(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
      onPressed: () async {
        Navigator.of(context).pop();
      },
      child: const Text(
        "No",
        style: TextStyle(color: Colors.white),
      ),
    );

    Widget continueButton = ElevatedButton(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.all<Color>(Colors.green),
        shape: WidgetStateProperty.all(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
      onPressed: () async {
        setState(() {
          tipoBalance == 'Pos'
              ? habilitarSaldoPos = true
              : habilitarSaldoPos = false;
        });

        // Cerrar el diálogo
        Navigator.of(context).pop();
      },
      child: const Text("Si", style: TextStyle(color: Colors.white)),
    );

    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text("Tipo de Balance:",
              style: TextStyle(color: Colors.white)),
          backgroundColor: const Color(0xFF04242C),
          content: StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) {
              return Theme(
                data: Theme.of(context).copyWith(
                  canvasColor: const Color(0xFF04242C),
                ),
                child: DropdownButtonFormField<String>(
                  value: tipoBalance,
                  onChanged: (String? newValue) {
                    setState(() {
                      tipoBalance = newValue!;
                      tipoBalance == 'Pos'
                          ? habilitarSaldoPos = true
                          : habilitarSaldoPos = false;
                    });
                  },
                  items: const [
                    DropdownMenuItem(
                      value: 'Pos',
                      child: Text('Balance Positivo',
                          style: TextStyle(color: Colors.white)),
                    ),
                    DropdownMenuItem(
                      value: 'Neg',
                      child: Text('Balance Negativo',
                          style: TextStyle(color: Colors.white)),
                    ),
                  ],
                  decoration: InputDecoration(
                    labelText: 'Signo Balance:',
                    labelStyle: const TextStyle(
                      color: Color(0xFF00BFA5),
                    ),
                    prefixIcon: const Icon(
                      Icons.watch_later,
                      color: Color(0xFF00BFA5),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(18),
                      borderSide: const BorderSide(color: Color(0xFF00BFA5)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(18),
                      borderSide: const BorderSide(color: Color(0xFF00BFA5)),
                    ),
                  ),
                ),
              );
            },
          ),
          actions: [
            cancelButton,
            continueButton,
          ],
        );
      },
    );
  }

  // Pastel real por cuenta: una sección por cuenta con sus gastos del periodo.
  // Los montos están en la moneda principal (monto_base) y se etiquetan con moneda_base.
  Widget _buildPorCuenta() {
    final conGastos = cuentasReporte.where((c) => c.gastos > 0).toList();
    if (conGastos.isEmpty) {
      return const Center(
        child: Text(
          'Aún no hay gastos en este periodo',
          style: TextStyle(color: Colors.white),
        ),
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const SizedBox(width: 10),
        GestureDetector(
          onTap: () => context.go('/graficos'),
          child: SizedBox(
            width: 120,
            height: 120,
            child: PieChart(
              PieChartData(
                sectionsSpace: 1,
                centerSpaceRadius: 18,
                sections: [
                  for (var i = 0; i < conGastos.length; i++)
                    PieChartSectionData(
                      color: _colorCuenta(i),
                      value: conGastos[i].gastos,
                      title: '',
                      radius: 38,
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: ListView.builder(
            padding: EdgeInsets.zero,
            itemCount: conGastos.length > 5 ? 5 : conGastos.length,
            itemBuilder: (context, i) {
              final c = conGastos[i];
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: _colorCuenta(i),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        c.nombre,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    Text(
                      '${c.gastosExacto} ${c.monedaBase}',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(width: 10),
      ],
    );
  }

  Color _colorCuenta(int i) => _coloresCuentas[i % _coloresCuentas.length];

  // Función para construir una gráfica dinámica basada en los valores de la categoría
  Widget _buildPieChart(List<double> data) {
    if (data[0] == 0 && data[1] == 0) {
      return Container(
        alignment: Alignment.center,
        child: const Text(
          'Aún no hay datos',
          style: TextStyle(color: Colors.white),
        ),
      );
    } else {
      return PieChart(
        PieChartData(
          sections: [
            PieChartSectionData(
              color: Colors.green,
              value: data[0],
              title: '',
            ),
            PieChartSectionData(
              color: Colors.red,
              value: data[1],
              title: '',
            ),
          ],
        ),
      );
    }
  }

//Función para mostrar un diálogo de confirmación para cambiar las fechas de la gráfica
  showValidateOTPResumen(BuildContext context) {
    Widget cancelButton = ElevatedButton(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.all<Color>(Colors.red),
        shape: WidgetStateProperty.all(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
      onPressed: () async {
        Navigator.of(context).pop();
      },
      child: const Text(
        "No",
        style: TextStyle(color: Colors.white),
      ),
    );

    Widget continueButton = ElevatedButton(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.all<Color>(Colors.green),
        shape: WidgetStateProperty.all(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
      onPressed: () async {
        resumen = null;
        fetchResumen(fechaResumen!);
        fetchPorCuenta(fechaResumen!);
        rangoFechasResumen();
        // Cerrar el diálogo
        Navigator.of(context).pop();
      },
      child: const Text("Si", style: TextStyle(color: Colors.white)),
    );

    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text(
            "Modificar Fecha Resumen:",
            style: TextStyle(color: Colors.white),
          ),
          backgroundColor:
              const Color(0xFF04242C), // Cambia el color de fondo aquí
          content: StatefulBuilder(
            builder: (BuildContext context, StateSetter setState) {
              return Theme(
                data: Theme.of(context).copyWith(
                  canvasColor: const Color(
                      0xFF04242C), // Cambia el color de fondo del menú desplegable aquí
                ),
                child: DropdownButtonFormField<String>(
                  value: fechaResumen,
                  onChanged: (String? newValue) {
                    setState(() {
                      fechaResumen = newValue!;
                    });
                  },
                  items: const [
                    DropdownMenuItem(
                      value: 'Día',
                      child: Text('Día Actual',
                          style: TextStyle(color: Colors.white)),
                    ),
                    DropdownMenuItem(
                      value: 'Semana',
                      child: Text('Semana Actual',
                          style: TextStyle(color: Colors.white)),
                    ),
                    DropdownMenuItem(
                      value: 'Mes',
                      child: Text('Mes Actual',
                          style: TextStyle(color: Colors.white)),
                    ),
                    DropdownMenuItem(
                      value: 'Año',
                      child: Text('Año Actual',
                          style: TextStyle(color: Colors.white)),
                    ),
                  ],
                  decoration: InputDecoration(
                    labelText: 'Fecha:',
                    labelStyle: const TextStyle(
                      color: Colors.white,
                    ),
                    prefixIcon: const Icon(
                      Icons.watch_later,
                      color: Color(0xFF00BFA5),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(18),
                      borderSide: const BorderSide(color: Color(0xFF00BFA5)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(18),
                      borderSide: const BorderSide(color: Color(0xFF00BFA5)),
                    ),
                    filled: true,
                    fillColor: const Color(0xFF044454),
                  ),
                ),
              );
            },
          ),
          actions: [
            cancelButton,
            continueButton,
          ],
        );
      },
    );
  }
}

/// Respuesta de GET /reportes/resumen: totales del periodo ya calculados en
/// el backend, en la moneda principal (monto_base).
class ResumenReporte {
  final String ingresosExacto;
  double get ingresos => Dinero.visual(ingresosExacto);
  final String gastosExacto;
  double get gastos => Dinero.visual(gastosExacto);
  final String balanceExacto;
  double get balance => Dinero.visual(balanceExacto);
  final int cantidad;

  ResumenReporte({
    required Object ingresos,
    required Object gastos,
    required Object balance,
    required this.cantidad,
  }) : ingresosExacto = Dinero.lectura(ingresos), gastosExacto = Dinero.lectura(gastos), balanceExacto = Dinero.lectura(balance);

  factory ResumenReporte.fromMap(Map<String, dynamic> map) {
    return ResumenReporte(
      ingresos: map['ingresos'],
      gastos: map['gastos'],
      balance: map['balance'],
      cantidad: (map['cantidad'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Una fila de GET /reportes/por-cuenta: montos en la moneda principal
/// (monto_base) y datos de la cuenta traídos con $lookup.
class CuentaReporte {
  final String cuentaId;
  final String nombre;
  final String moneda;
  final String monedaBase;
  final String ingresosExacto;
  double get ingresos => Dinero.visual(ingresosExacto);
  final String gastosExacto;
  double get gastos => Dinero.visual(gastosExacto);
  final String balanceExacto;
  double get balance => Dinero.visual(balanceExacto);
  final String saldoExacto;
  double get saldo => Dinero.visual(saldoExacto);

  CuentaReporte({
    required this.cuentaId,
    required this.nombre,
    required this.moneda,
    required this.monedaBase,
    required Object ingresos,
    required Object gastos,
    required Object balance,
    required Object saldo,
  }) : ingresosExacto = Dinero.lectura(ingresos), gastosExacto = Dinero.lectura(gastos), balanceExacto = Dinero.lectura(balance), saldoExacto = Dinero.lectura(saldo);

  factory CuentaReporte.fromMap(Map<String, dynamic> map) {
    return CuentaReporte(
      cuentaId: map['cuenta_id']?.toString() ?? '',
      nombre: map['nombre_cuenta']?.toString() ?? 'Cuenta',
      moneda: map['moneda']?.toString() ?? '',
      monedaBase: map['moneda_base']?.toString() ?? '',
      ingresos: map['ingresos'],
      gastos: map['gastos'],
      balance: map['balance'],
      saldo: map['saldo'],
    );
  }
}

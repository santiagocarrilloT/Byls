# Byls

App de finanzas personales (Flutter) con backend Node.js + MongoDB y caché Redis opcional.

- `lib/`: app Flutter (cuentas, transacciones, transferencias, presupuestos, notificaciones, reportes, pagos automáticos).
- `backend/`: API REST. Ver [backend/README.md](backend/README.md) (variables de entorno, Redis, scheduler, endpoints).

## Requisitos

- Flutter 3.38 o superior (Dart ≥ 3.10; el `pubspec.lock` se resolvió con un SDK más reciente, así que usa el último estable).
- Node.js ≥ 18, un MongoDB con replica set (Atlas sirve) y, opcionalmente, Redis (`cd backend && docker compose up -d`).

## Ejecutar

```bash
# 1. Backend
cd backend && cp .env.example .env   # completa MONGODB_URI, JWT_SECRET, etc.
npm install && npm run init-db && npm start

# 2. App
flutter pub get
flutter run                                              # emulador Android: usa 10.0.2.2:3000
flutter run --dart-define=API_URL=http://192.168.1.50:3000/api   # celular físico / servidor
```

## Modo offline (RF-29/30)

Sin red, las lecturas salen de la caché local y las escrituras de transacciones, transferencias,
cuentas y categorías se guardan en una cola (`lib/services/offline/`) y se reenvían al volver la
conexión. Presupuestos, notificaciones y preferencias son solo lectura offline.
Para verlo: apaga el backend (o el modo avión), crea un movimiento y observa el banner
"Sin conexión · N cambios pendientes"; al volver la red se sincroniza solo o con el botón
"Sincronizar". Si el servidor rechaza un cambio, el banner lo indica.

## Pruebas

```bash
flutter analyze && flutter test
cd backend && MONGODB_URI="mongodb://127.0.0.1:27017/?replicaSet=rs0" MONGODB_DB=finanzas_test npm test
```

## Seguridad

Nunca subas `backend/.env` a git. Si una credencial se expuso, rótala (contraseña de Atlas,
`JWT_SECRET` y contraseña de Redis).

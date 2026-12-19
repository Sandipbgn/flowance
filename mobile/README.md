# flowance

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Lab: Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Cookbook: Useful Flutter samples](https://docs.flutter.dev/cookbook)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## Local-first architecture

This mobile app follows a local-first approach: the primary data store is local (SQLite via `sqflite`).
Network sync will be added as an optional feature in future (e.g., for paid plans or multi-device sync).
To try the local-only flow, run the app without starting the server.

### Important packages
- `sqflite` & `path_provider` - local database
- `uuid` - generating IDs for offline records

### Notable files
- `lib/core/local/db_provider.dart` - DB initialization
- `lib/core/local/local_expense_repository.dart` - Local expense CRUD
- `lib/core/repositories/unified_expense_repository.dart` - local-first repository that can integrate remote sync later

### Developer notes
- Add new entities using the repository pattern to keep a consistent local-first flow.
- Implement `Remote[Entity]Repository` and `SyncService` when introducing server sync.


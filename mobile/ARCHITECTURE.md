# Mobile-first, Local-first Architecture

This project has been updated to follow a mobile-first offline-first approach. The core principles and components are described below.

## Goals
- Store data locally on the device so the app works offline.
- Use a local-first repository pattern; interact with local repositories for primary reads/writes.
- Provide optional remote sync (server) integration later via a `Remote` repo and a `SyncService`.
- Ensure the code is scalable and each entity has an abstract repository to allow swapping implementations.

## Key Components
- `DBProvider` - Provides the SQLite database (via `sqflite`) and creates tables.
- `ExpenseRepository` - Repository interface defining CRUD operations for expenses.
- `LocalExpenseRepository` - Local SQLite implementation of `ExpenseRepository`.
- `RemoteExpenseRepository` - Remote (server) wrapper for `ExpenseService` (to be implemented later).
- `UnifiedExpenseRepository` - High-level, local-first implementation that uses `Local` as the source of truth and can optionally use `Remote` for syncing.
- `SyncService` - Responsible for synchronizing unsynced local changes to the remote server and pulling remote updates.

## How to Add a New Entity
1. Create a domain model with `toJson` and `fromJson` methods.
2. Define a repository interface (similar to `ExpenseRepository`).
3. Implement a local repository using `DBProvider`.
4. Optionally implement a remote repository to wrap existing remote services.
5. Create a Unified repository that uses the local repository as the primary storage.
6. Provide the repository via Provider in `main.dart`.

## Running and Testing
1. Install dependencies: `flutter pub get`.
2. Run the app: `flutter run`.
3. To enable sync (future): set `UnifiedExpenseRepository.syncEnabled` and implement sync logic in `SyncService`.

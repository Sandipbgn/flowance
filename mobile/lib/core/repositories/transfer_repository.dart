import '../../models/account_model.dart';

abstract class TransferRepository {
  Future<Transfer> createTransfer({
    required String fromAccountId,
    required String toAccountId,
    required double amount,
    required DateTime date,
    String note = '',
  });
  Future<List<Transfer>> getTransfers({DateTime? from, DateTime? to, String? accountId});
  Future<Transfer?> getTransferById(String id);
  Future<Transfer?> updateTransfer(Transfer transfer);
  Future<bool> deleteTransfer(String id);
}

import 'package:flutter/material.dart';

class AgentService extends ChangeNotifier {
  bool _isIterating = false;
  bool get isIterating => _isIterating;

  String _lastCommand = '';
  String get lastCommand => _lastCommand;

  // Handle different agent commands
  Future<void> processCommand(String command) async {
    if (command.startsWith('@agent')) {
      _lastCommand = command;

      if (command.contains('Continue')) {
        _isIterating = true;
        notifyListeners();
      }
      // Add other command handlers here
    }
  }

  // Called when user responds to "Continue to iterate?" prompt
  void respondToIterationPrompt(bool shouldContinue) {
    _isIterating = false;

    // Handle the user's response
    if (shouldContinue) {
      // Implement the continuation logic here
      debugPrint('User chose to continue iteration');
    } else {
      debugPrint('User chose to stop iteration');
    }

    notifyListeners();
  }
}

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import '../../core/constants/api_constants.dart';
import '../../core/utils/api_utils.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/storage_service.dart';

class ApiTestScreen extends StatefulWidget {
  const ApiTestScreen({super.key});

  @override
  State<ApiTestScreen> createState() => _ApiTestScreenState();
}

class _ApiTestScreenState extends State<ApiTestScreen> {
  final AuthService _authService = AuthService();
  final StorageService _storageService = StorageService();

  bool _isConnected = false;
  bool _isLoading = false;
  String _statusMessage = 'Press "Test Connection" to begin';
  String _serverVersion = '';
  String _authStatus = 'Not authenticated';

  // Network diagnostics results
  Map<String, dynamic> _diagnosticResults = {};
  bool _isDiagnosticsRunning = false;

  // Controller for custom endpoint testing
  final TextEditingController _endpointController =
      TextEditingController(text: '/health');
  final TextEditingController _methodController =
      TextEditingController(text: 'GET');
  String _customEndpointResponse = '';
  bool _customEndpointLoading = false;

  @override
  void dispose() {
    _endpointController.dispose();
    _methodController.dispose();
    super.dispose();
  }

  Future<void> _testConnection() async {
    setState(() {
      _isLoading = true;
      _statusMessage = 'Testing connection...';
    });

    try {
      final isConnected = await ApiUtils.testConnection();

      setState(() {
        _isConnected = isConnected;
        _statusMessage = isConnected
            ? 'Successfully connected to the API'
            : 'Failed to connect to the API';
        _isLoading = false;
      });

      if (isConnected) {
        _fetchServerInfo();
      }
    } catch (e) {
      setState(() {
        _isConnected = false;
        _statusMessage = 'Error: ${e.toString()}';
        _isLoading = false;
      });
    }
  }

  Future<void> _runDiagnostics() async {
    setState(() {
      _isDiagnosticsRunning = true;
      _diagnosticResults = {};
    });

    try {
      final results = await ApiUtils.runNetworkDiagnostics();
      setState(() {
        _diagnosticResults = results;
      });
    } catch (e) {
      setState(() {
        _diagnosticResults = {
          'error': e.toString(),
        };
      });
    } finally {
      setState(() {
        _isDiagnosticsRunning = false;
      });
    }
  }

  Future<void> _testAuth() async {
    setState(() {
      _isLoading = true;
      _authStatus = 'Testing authentication...';
    });

    try {
      // Use the testBackendConnection method from AuthService
      final result = await _authService.testBackendConnection();

      setState(() {
        _authStatus = result['success']
            ? 'Authenticated successfully'
            : 'Authentication failed: ${result['message']}';
      });
    } catch (e) {
      setState(() {
        _authStatus = 'Auth error: ${e.toString()}';
      });
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  Future<void> _fetchServerInfo() async {
    try {
      final response = await http
          .get(
            Uri.parse('${ApiConstants.baseUrl}/health'),
            headers: ApiConstants.headers,
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        setState(() {
          _serverVersion = data['version'] ?? 'Unknown';
        });
      }
    } catch (e) {
      setState(() {
        _serverVersion = 'Error fetching version';
      });
    }
  }

  Future<void> _testCustomEndpoint() async {
    if (_endpointController.text.isEmpty) {
      return;
    }

    setState(() {
      _customEndpointLoading = true;
      _customEndpointResponse = 'Loading...';
    });

    try {
      String endpoint = _endpointController.text;
      // Add baseUrl if the endpoint doesn't start with http
      final url = endpoint.startsWith('http')
          ? endpoint
          : '${ApiConstants.baseUrl}${endpoint.startsWith('/') ? endpoint : '/$endpoint'}';

      final token = await _storageService.getToken();
      final headers = token != null && token.isNotEmpty
          ? ApiConstants.authHeaders(token)
          : ApiConstants.headers;

      http.Response response;

      switch (_methodController.text.toUpperCase()) {
        case 'GET':
          response = await http.get(Uri.parse(url), headers: headers);
          break;
        case 'POST':
          response = await http.post(Uri.parse(url), headers: headers);
          break;
        case 'PUT':
          response = await http.put(Uri.parse(url), headers: headers);
          break;
        case 'DELETE':
          response = await http.delete(Uri.parse(url), headers: headers);
          break;
        default:
          throw Exception('Unsupported method: ${_methodController.text}');
      }

      setState(() {
        _customEndpointResponse =
            'Status: ${response.statusCode}\n\n${response.body}';
        _customEndpointLoading = false;
      });
    } catch (e) {
      setState(() {
        _customEndpointResponse = 'Error: ${e.toString()}';
        _customEndpointLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('API Connection Test'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // API Configuration Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'API Configuration',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    const Text('Base URL: ${ApiConstants.baseUrl}'),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: _isLoading ? null : _testConnection,
                      child:
                          Text(_isLoading ? 'Testing...' : 'Test Connection'),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Icon(
                          _isConnected ? Icons.check_circle : Icons.error,
                          color: _isConnected ? Colors.green : Colors.red,
                        ),
                        const SizedBox(width: 8),
                        Expanded(child: Text(_statusMessage)),
                      ],
                    ),
                    if (_serverVersion.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text('Server Version: $_serverVersion'),
                    ],
                  ],
                ),
              ),
            ),

            // Network Diagnostics Card
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Network Diagnostics',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Diagnose connectivity issues like "No route to host" errors',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: _isDiagnosticsRunning ? null : _runDiagnostics,
                      child: Text(_isDiagnosticsRunning
                          ? 'Running tests...'
                          : 'Run Network Diagnostics'),
                    ),
                    const SizedBox(height: 16),
                    if (_diagnosticResults.isNotEmpty) ...[
                      if (_diagnosticResults.containsKey('dns')) ...[
                        _buildDiagnosticItem(
                          'DNS Resolution',
                          _diagnosticResults['dns']['success'],
                          _diagnosticResults['dns']['success']
                              ? 'Resolved to: ${_diagnosticResults['dns']['resolvedIp']}'
                              : 'Error: ${_diagnosticResults['dns']['error']}',
                        ),
                        const SizedBox(height: 8),
                      ],
                      if (_diagnosticResults.containsKey('socket')) ...[
                        _buildDiagnosticItem(
                          'Socket Connection',
                          _diagnosticResults['socket']['success'],
                          _diagnosticResults['socket']['success']
                              ? 'Port is open and accessible'
                              : 'Error: ${_diagnosticResults['socket']['error']}',
                        ),
                        const SizedBox(height: 8),
                      ],
                      if (_diagnosticResults.containsKey('http')) ...[
                        _buildDiagnosticItem(
                          'HTTP Request',
                          _diagnosticResults['http']['success'],
                          _diagnosticResults['http']['success']
                              ? 'Status Code: ${_diagnosticResults['http']['statusCode']}'
                              : 'Error: ${_diagnosticResults['http']['error']}',
                        ),
                      ],
                      const SizedBox(height: 16),
                      if (_diagnosticResults.containsKey('socket') &&
                          !_diagnosticResults['socket']['success'] &&
                          (_diagnosticResults['socket']['error'] ?? '')
                              .toString()
                              .contains('No route to host')) ...[
                        _buildTroubleshootingTip('No Route To Host Error', [
                          '1. Make sure your Android device and computer are connected to the same network.',
                          '2. Check if any firewall is blocking port ${Uri.parse(ApiConstants.baseUrl).port}.',
                          '3. Try using your computer\'s LAN IP address (not localhost or 127.0.0.1).',
                          '4. Temporarily disable your computer\'s firewall for testing.',
                          '5. Make sure your NestJS server is running and bound to 0.0.0.0 instead of localhost.',
                        ]),
                      ],
                      if (_diagnosticResults.containsKey('dns') &&
                          !_diagnosticResults['dns']['success']) ...[
                        _buildTroubleshootingTip('DNS Resolution Error', [
                          '1. Try using an IP address instead of a hostname.',
                          '2. Check your internet connection on the mobile device.',
                          '3. If using a custom hostname, make sure it\'s properly set up.',
                        ]),
                      ],
                    ],
                  ],
                ),
              ),
            ),

            // Authentication Test Card
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Authentication Test',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: _isLoading ? null : _testAuth,
                      child: Text(
                          _isLoading ? 'Testing...' : 'Test Authentication'),
                    ),
                    const SizedBox(height: 8),
                    Text(_authStatus),
                  ],
                ),
              ),
            ),

            // Custom Endpoint Test Card
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Custom Endpoint Test',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          flex: 1,
                          child: TextField(
                            controller: _methodController,
                            decoration: const InputDecoration(
                              labelText: 'Method',
                              hintText: 'GET',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 3,
                          child: TextField(
                            controller: _endpointController,
                            decoration: const InputDecoration(
                              labelText: 'Endpoint',
                              hintText: '/health',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed:
                          _customEndpointLoading ? null : _testCustomEndpoint,
                      child: Text(_customEndpointLoading
                          ? 'Testing...'
                          : 'Test Endpoint'),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(8.0),
                      decoration: BoxDecoration(
                        color: Theme.of(context).cardColor,
                        border: Border.all(color: Colors.grey),
                        borderRadius: BorderRadius.circular(4.0),
                      ),
                      width: double.infinity,
                      child: SingleChildScrollView(
                        child: Text(
                          _customEndpointResponse,
                          style: const TextStyle(fontFamily: 'monospace'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDiagnosticItem(String title, bool success, String message) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          success ? Icons.check_circle : Icons.error,
          color: success ? Colors.green : Colors.red,
          size: 20,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
              Text(message),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTroubleshootingTip(String title, List<String> tips) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.amber.shade50,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.amber.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.lightbulb, color: Colors.amber.shade800),
              const SizedBox(width: 8),
              Text(
                title,
                style: TextStyle(
                    fontWeight: FontWeight.bold, color: Colors.amber.shade800),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ...tips.map((tip) => Padding(
                padding: const EdgeInsets.only(bottom: 4.0),
                child: Text(tip),
              )),
        ],
      ),
    );
  }
}

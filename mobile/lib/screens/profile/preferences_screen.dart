import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/services/reminder_service.dart';
import '../../core/services/preferences_service.dart';
import '../../widgets/settings_widgets.dart';
import '../../widgets/ui.dart';

class PreferencesScreen extends StatelessWidget {
  const PreferencesScreen({super.key});

  Future<void> _updatePreference(
    BuildContext context,
    Map<String, dynamic> changes,
  ) async {
    final ok = await context.read<PreferencesService>().update(changes);
    if (!context.mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'Saved on this device. It will sync when you are back online.',
            ),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<PreferencesService>();

    final currentDateFormat =
        PreferencesService.dateFormats.contains(prefs.dateFormat)
            ? prefs.dateFormat
            : PreferencesService.dateFormats.first;
    final currentTheme = const {'system', 'light', 'dark'}.contains(prefs.theme)
        ? prefs.theme
        : 'system';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Preferences'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FlowCard(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Formatting',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 16),
                  InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () async {
                      final code = await showCurrencySheet(context, prefs.currency);
                      if (code != null && code != prefs.currency && context.mounted) {
                        _updatePreference(context, {'currency': code});
                      }
                    },
                    child: InputDecorator(
                      decoration: const InputDecoration(labelText: 'Currency', prefixIcon: Icon(Icons.payments_outlined), suffixIcon: Icon(Icons.arrow_drop_down)),
                      child: Text('${prefs.currencyInfo.code} · ${prefs.currencyInfo.symbol} · ${prefs.currencyInfo.name}', maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Preview: ${prefs.formatMoney(1234.50)}. Changing currency relabels your amounts, it does not convert them.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    value: currentDateFormat,
                    decoration: const InputDecoration(
                      labelText: 'Date format',
                      prefixIcon: Icon(Icons.calendar_today_outlined),
                    ),
                    items: PreferencesService.dateFormats
                        .map(
                          (f) => DropdownMenuItem(
                            value: f,
                            child: Text(f),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value != null && value != prefs.dateFormat) {
                        _updatePreference(context, {'dateFormat': value});
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Preview: ${prefs.formatDate(DateTime.now())}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
            ),
          ),
          const SizedBox(height: 16),
          FlowCard(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Appearance',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(
                          value: 'system',
                          label: Text('System'),
                        ),
                        ButtonSegment(
                          value: 'light',
                          label: Text('Light'),
                        ),
                        ButtonSegment(
                          value: 'dark',
                          label: Text('Dark'),
                        ),
                      ],
                      selected: {currentTheme},
                      onSelectionChanged: (selection) {
                        final next = selection.first;
                        if (next != prefs.theme) {
                          _updatePreference(context, {'theme': next});
                        }
                      },
                    ),
                  ),
                ],
            ),
          ),
          const SizedBox(height: 16),
          SettingsGroup(title: 'Notifications', children: [
            SettingsSwitch(
              icon: Icons.warning_amber_rounded,
              title: 'Budget alerts',
              subtitle: 'Get notified when you are close to or over a budget',
              value: prefs.budgetAlerts,
              onChanged: (value) => _updatePreference(context, {
                'notifications': {'budgetAlerts': value},
              }),
            ),
            SettingsSwitch(
              icon: Icons.alarm,
              title: 'Daily reminder',
              subtitle: 'A nudge at 8 pm to log the day\'s spending',
              value: prefs.summaryReminders,
              onChanged: (value) async {
                final reminders = context.read<ReminderService>();
                await _updatePreference(context, {
                  'notifications': {'summaryReminders': value},
                });
                final scheduled = await reminders.apply(value, ask: true);
                if (value && !scheduled && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('Allow notifications for Flowance in your phone settings to get the reminder.'),
                  ));
                }
              },
            ),
          ]),
        ],
      ),
    );
  }
}

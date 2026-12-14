import 'package:flutter/material.dart';
import 'package:m3x/m3x.dart';
import 'package:provider/provider.dart';
import 'package:tgcrawl/tgback.dart';

// ignore: camel_case_types
typedef loginPhoneStage = LoginPhoneStage;

class LoginPhoneStage extends StatelessWidget {
  const LoginPhoneStage({super.key});

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme textTheme = Theme.of(context).textTheme;

    return Scaffold(
      body: SafeArea(
        child: Consumer<tgProvider>(
          builder: (context, provider, child) {
            final bool isValid = provider.numberValidation['valid'] == true;
            final String infoKey =
                provider.numberValidation['info']?.toString() ?? '';
            final String errorArg =
                provider.numberValidation['error']?.toString() ?? '';
            final String validationText = provider
                .dict(infoKey)
                .replaceAll('(INFO)', errorArg);
            final bool isEmptyState = infoKey == 'enter_number_empty';

            return Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 24,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 88,
                        height: 88,
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(26),
                        ),
                        child: Icon(
                          Icons.dialpad_rounded,
                          size: 44,
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(height: 24),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: LinearProgressIndicator(
                          value: provider.loginState == 0.0
                              ? null
                              : provider.loginState,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(height: 16),
                      CardGroup(
                        children: [
                          Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  provider.dict('login_title'),
                                  style: textTheme.headlineSmall?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: scheme.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  provider.dict('login_desc'),
                                  style: textTheme.bodyMedium?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                    height: 1.4,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                TextField(
                                  controller: provider.number,
                                  autofocus: true,
                                  keyboardType: TextInputType.phone,
                                  textInputAction: TextInputAction.done,
                                  onChanged: (number) {
                                    provider.validateNumber(number);
                                  },
                                  onSubmitted: (_) {
                                    if (isValid) {
                                      provider.doNumberLogin();
                                    }
                                  },
                                  decoration: InputDecoration(
                                    prefixIcon: const Icon(
                                      Icons.dialpad_rounded,
                                    ),
                                    labelText: provider.dict('enter_phone'),
                                    filled: true,
                                    fillColor: scheme.surfaceContainerHighest,
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(14),
                                      borderSide: BorderSide(
                                        color: scheme.outline,
                                      ),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(14),
                                      borderSide: BorderSide(
                                        color: scheme.outlineVariant,
                                      ),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(14),
                                      borderSide: BorderSide(
                                        color: scheme.primary,
                                        width: 2,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    Icon(
                                      isValid
                                          ? Icons.check_circle_outline_rounded
                                          : isEmptyState
                                              ? Icons.info_outline_rounded
                                              : Icons.error_outline_rounded,
                                      size: 18,
                                      color: isValid
                                          ? scheme.primary
                                          : isEmptyState
                                              ? scheme.onSurfaceVariant
                                              : scheme.error,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        validationText,
                                        style: textTheme.bodyMedium?.copyWith(
                                          fontWeight: FontWeight.w600,
                                          color: isValid
                                              ? scheme.primary
                                              : isEmptyState
                                                  ? scheme.onSurfaceVariant
                                                  : scheme.error,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 15),
                        child: FilledButton.icon(
                          onPressed: isValid
                              ? () => provider.doNumberLogin()
                              : null,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(52),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          iconAlignment: IconAlignment.end,
                          icon: const Icon(Icons.navigate_next_rounded),
                          label: Text(provider.dict('next')),
                        ),
                      ),
                      if (provider.status.isNotEmpty)
                        TextPart.infoShort(
                          title: provider.status,
                          subtitle: '',
                          action: () {},
                          context: context,
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

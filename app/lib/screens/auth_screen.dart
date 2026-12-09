import 'package:flutter/material.dart';

import '../auth/auth_api.dart';
import '../auth/auth_controller.dart';
import '../auth/auth_models.dart';
import '../ui/components.dart';
import '../ui/cidn_format.dart';
import 'welcome_screen.dart';

enum AccountAction { login, register, recover, rename, password, codes }

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key, required this.auth});
  final AuthController auth;
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  AccountAction? _action;
  @override
  void initState() {
    super.initState();
    if (widget.auth.loginCidn != null || widget.auth.message != null) {
      _action = AccountAction.login;
    }
  }

  @override
  Widget build(BuildContext context) => _action == null
      ? WelcomeScreen(
          onStart: () => setState(() => _action = AccountAction.register),
          onLogin: () => setState(() => _action = AccountAction.login),
          onRecover: () => setState(() => _action = AccountAction.recover),
        )
      : AccountFormScreen(
          key: ValueKey(_action),
          auth: widget.auth,
          action: _action!,
          onBack: () => setState(() => _action = null),
          onAction: (action) => setState(() => _action = action),
        );
}

class AccountFormScreen extends StatefulWidget {
  const AccountFormScreen({
    super.key,
    required this.auth,
    required this.action,
    this.onBack,
    this.onAction,
  });
  final AuthController auth;
  final AccountAction action;
  final VoidCallback? onBack;
  final ValueChanged<AccountAction>? onAction;
  @override
  State<AccountFormScreen> createState() => _AccountFormScreenState();
}

class _AccountFormScreenState extends State<AccountFormScreen> {
  final _form = GlobalKey<FormState>();
  final _username = TextEditingController();
  final _cidn = TextEditingController();
  final _password = TextEditingController();
  final _newPassword = TextEditingController();
  final _confirm = TextEditingController();
  final _code = TextEditingController();
  String? _error;
  bool _submitting = false;
  bool get _newSecret => [
    AccountAction.register,
    AccountAction.recover,
    AccountAction.password,
  ].contains(widget.action);
  String get _title => switch (widget.action) {
    AccountAction.login => 'Log In',
    AccountAction.register => 'Create Account',
    AccountAction.recover => 'Recover Account',
    AccountAction.rename => 'Edit Username',
    AccountAction.password => 'Change Password',
    AccountAction.codes => 'Replace Recovery Codes',
  };
  String get _submitLabel => switch (widget.action) {
    AccountAction.rename => 'Save Changes',
    AccountAction.password => 'Update Password',
    AccountAction.codes => 'Generate New Codes',
    _ => _title,
  };
  String get _progressLabel => switch (widget.action) {
    AccountAction.login => 'Logging In…',
    AccountAction.register => 'Creating Account…',
    AccountAction.recover => 'Recovering Account…',
    AccountAction.rename => 'Saving Changes…',
    AccountAction.password => 'Updating Password…',
    AccountAction.codes => 'Generating New Codes…',
  };

  @override
  void initState() {
    super.initState();
    _cidn.text = formatCidn(widget.auth.loginCidn ?? '');
    _username.text = widget.auth.session?.profile.username ?? '';
  }

  @override
  void dispose() {
    for (final field in [
      _username,
      _cidn,
      _password,
      _newPassword,
      _confirm,
      _code,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting || widget.auth.busy || !_form.currentState!.validate()) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _error = null;
      _submitting = true;
    });
    try {
      final auth = widget.auth;
      switch (widget.action) {
        case AccountAction.login:
          await auth.login(unformatCidn(_cidn.text), _password.text);
        case AccountAction.register:
          await auth.register(_username.text, _newPassword.text);
        case AccountAction.recover:
          await auth.recover(_code.text.trim(), _newPassword.text);
        case AccountAction.rename:
          await auth.rename(_username.text);
        case AccountAction.password:
          await auth.changePassword(_password.text, _newPassword.text);
        case AccountAction.codes:
          await auth.rotateCodes(_password.text);
      }
      if (!mounted) return;
      for (final field in [_password, _newPassword, _confirm, _code]) {
        field.clear();
      }
      if (widget.action == AccountAction.rename) Navigator.pop(context);
    } on AuthFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.auth,
    builder: (context, _) {
      final busy = widget.auth.busy || _submitting;
      return PopScope(
        canPop: !busy,
        child: Scaffold(
          appBar: AppBar(
            title: Text(_title),
            leading: widget.onBack == null
                ? null
                : BackButton(onPressed: busy ? null : widget.onBack),
          ),
          body: SafeArea(
            child: PageContent(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 32),
                  child: SupportingText(switch (widget.action) {
                    AccountAction.login =>
                      'Logging In signs out your other device.',
                    AccountAction.register => 'Choose a username and password. Connect will assign your permanent 10-digit CIDN.',
                    AccountAction.recover => 'Forgot your CIDN or password? Use one recovery code. All previous codes and sessions will be replaced.',
                    AccountAction.rename => 'Your CIDN stays the same. Your old username will become available.',
                    AccountAction.password => 'This signs out every device. Your recovery codes stay valid.',
                    AccountAction.codes => 'Your current password is required. All old recovery codes become invalid immediately.',
                  }),
                ),
                if (widget.auth.message != null && widget.onAction != null) ...[
                  Text(
                    widget.auth.message!,
                    key: const ValueKey('auth-notice'),
                  ),
                  const SizedBox(height: 16),
                ],
                Form(
                  key: _form,
                  child: AutofillGroup(
                    child: Column(
                      children: [
                        if ([
                          AccountAction.register,
                          AccountAction.rename,
                        ].contains(widget.action)) ...[
                          TextFormField(
                            key: const ValueKey('username-field'),
                            controller: _username,
                            enabled: !busy,
                            autocorrect: false,
                            enableSuggestions: false,
                            maxLength: 32,
                            textInputAction: TextInputAction.next,
                            decoration: textFieldDecoration(
                              context,
                              label: 'Username',
                              hint: 'your_name',
                              prefix: '@',
                            ),
                            validator: usernameError,
                          ),
                          if (widget.action != AccountAction.rename)
                            const SizedBox(height: 16),
                        ],
                        if (widget.action == AccountAction.login) ...[
                          TextFormField(
                            key: const ValueKey('cidn-field'),
                            controller: _cidn,
                            enabled: !busy,
                            keyboardType: TextInputType.number,
                            inputFormatters: [const CidnInputFormatter()],
                            maxLength: 12,
                            buildCounter: (
                              context, {
                              required currentLength,
                              required isFocused,
                              maxLength,
                            }) => Text('${unformatCidn(_cidn.text).length}/10'),
                            autofillHints: const [AutofillHints.username],
                            decoration: textFieldDecoration(
                              context,
                              label: 'CIDN',
                              hint: 'Your 10-digit CIDN',
                            ),
                            textInputAction: TextInputAction.next,
                            validator: (value) =>
                                cidnError(unformatCidn(value ?? '')),
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (widget.action == AccountAction.recover) ...[
                          TextFormField(
                            key: const ValueKey('recovery-code-field'),
                            controller: _code,
                            enabled: !busy,
                            autocorrect: false,
                            enableSuggestions: false,
                            enableIMEPersonalizedLearning: false,
                            maxLength: 35,
                            obscureText: true,
                            decoration: textFieldDecoration(
                              context,
                              label: 'Recovery Code',
                              hint: 'One of your saved codes',
                            ),
                            validator: recoveryCodeError,
                          ),
                          const SizedBox(height: 16),
                        ],
                        if ([
                          AccountAction.login,
                          AccountAction.password,
                          AccountAction.codes,
                        ].contains(widget.action)) ...[
                          PasswordField(
                            fieldKey: const ValueKey('password-field'),
                            controller: _password,
                            enabled: !busy,
                            label: widget.action == AccountAction.login
                                ? 'Password'
                                : 'Current Password',
                            validator: currentPasswordError,
                            showHint: widget.action != AccountAction.password,
                          ),
                          const SizedBox(height: 16),
                        ],
                        if (_newSecret) ...[
                          PasswordField(
                            fieldKey: const ValueKey('new-password-field'),
                            controller: _newPassword,
                            enabled: !busy,
                            label: widget.action == AccountAction.register
                                ? 'Password'
                                : 'New Password',
                            isNew: true,
                            validator: newPasswordError,
                            showHint: false,
                          ),
                          const SizedBox(height: 16),
                          PasswordField(
                            fieldKey: const ValueKey('confirm-password-field'),
                            controller: _confirm,
                            enabled: !busy,
                            label: 'Confirm Password',
                            showHint: false,
                            isNew: true,
                            validator: (value) =>
                                value == _newPassword.text && value!.isNotEmpty
                                ? null
                                : 'Passwords do not match.',
                          ),
                          const SizedBox(height: 16),
                          const SupportingText(
                            'Use 15–128 characters. Common passwords and passwords containing your username or CIDN are rejected.',
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        _error!,
                        key: const ValueKey('auth-error'),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  ),
                SizedBox(
                  height: widget.action == AccountAction.rename ? 12 : 24,
                ),
                FilledButton(
                  key: const ValueKey('submit-account'),
                  onPressed: busy ? null : _submit,
                  child: busy
                      ? Semantics(
                          liveRegion: true,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Flexible(
                                child: Text(
                                  _progressLabel,
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ],
                          ),
                        )
                      : Text(_submitLabel),
                ),
                if (widget.onAction != null) ...[
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => widget.onAction!(
                            widget.action == AccountAction.login
                                ? AccountAction.register
                                : AccountAction.login,
                          ),
                    child: Text(
                      widget.action == AccountAction.login
                          ? 'Create an Account'
                          : 'Back to Log In',
                    ),
                  ),
                  if (widget.action != AccountAction.recover)
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => widget.onAction!(AccountAction.recover),
                      child: const Text('Forgot CIDN or Password?'),
                    ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}

class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.fieldKey,
    required this.controller,
    required this.label,
    required this.validator,
    required this.enabled,
    this.isNew = false,
    this.showHint = true,
  });
  final Key fieldKey;
  final TextEditingController controller;
  final String label;
  final FormFieldValidator<String> validator;
  final bool enabled;
  final bool isNew;
  final bool showHint;
  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _hidden = true;
  @override
  Widget build(BuildContext context) => TextFormField(
    key: widget.fieldKey,
    controller: widget.controller,
    enabled: widget.enabled,
    obscureText: _hidden,
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    autofillHints: [
      widget.isNew ? AutofillHints.newPassword : AutofillHints.password,
    ],
    keyboardType: TextInputType.visiblePassword,
    textInputAction: TextInputAction.next,
    decoration:
        textFieldDecoration(
          context,
          label: widget.label,
          hint: !widget.showHint
              ? null
              : widget.isNew
              ? 'An uncommon password or passphrase'
              : 'Your password',
        ).copyWith(
          suffixIcon: IconButton(
            tooltip: _hidden ? 'Show Password' : 'Hide Password',
            onPressed: widget.enabled
                ? () => setState(() => _hidden = !_hidden)
                : null,
            icon: Icon(
              _hidden
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
            ),
          ),
        ),
    validator: widget.validator,
  );
}

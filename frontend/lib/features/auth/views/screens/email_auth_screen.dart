import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:hazard_app/features/auth/providers/auth_provider.dart';
import 'package:hazard_app/features/auth/providers/states/auth_provider_state.dart';
import 'package:hazard_app/features/auth/views/screens/auth_screen.dart';
import 'package:hazard_app/features/auth/views/screens/forgot_password_screen.dart';
import 'package:hazard_app/features/shared/extensions/context_extension.dart';
import 'package:hazard_app/others/app_colors.dart';
import 'package:hazard_app/others/app_wrapper.dart';
import 'package:go_router/go_router.dart';

/// Email + password sign-in / sign-up. Talks to the backend
/// `/api/auth/email-password/login` and `/register` endpoints via the auth
/// provider, then lands on the app wrapper exactly like the OAuth flows.
class EmailAuthScreen extends ConsumerStatefulWidget {
  const EmailAuthScreen({
    super.key,
    this.initiallyRegister = false,
    this.testOnly = false,
  });

  static const route = '/test/email-auth';

  final bool initiallyRegister;
  final bool testOnly;

  @override
  ConsumerState<EmailAuthScreen> createState() => _EmailAuthScreenState();
}

class _EmailAuthScreenState extends ConsumerState<EmailAuthScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  bool _isRegister = false;
  bool _obscure = true;

  @override
  void initState() {
    super.initState();
    _isRegister = widget.initiallyRegister;
  }

  void _back() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(AuthScreen.route);
    }
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    final notifier = ref.read(providerOfAuth.notifier);
    if (_isRegister) {
      notifier.registerWithEmail(email: email, password: password);
    } else {
      notifier.signInWithEmail(email: email, password: password);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<SignInWithEmailState>(
      providerOfAuth.select((value) => value.signInWithEmailState),
      (previous, next) {
        next.maybeWhen(
          success: () => context.go(AppWrapper.route),
          error: (error) => context.showErrorToast(message: error.message),
          orElse: () {},
        );
      },
    );

    final isLoading = ref.watch(
      providerOfAuth.select(
        (value) => value.signInWithEmailState is SignInWithEmailStateLoading,
      ),
    );

    return Scaffold(
      backgroundColor: const Color(0xFFF7F5F2),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.black),
        leading: BackButton(onPressed: _back),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(horizontal: 24.spMin),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 480.w),
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.testOnly) ...[
                      Text(
                        'TEST ONLY',
                        style: TextStyle(
                          fontSize: 12.spMin,
                          fontWeight: FontWeight.w700,
                          color: AppColors.sectionLabel,
                          letterSpacing: 0.6,
                        ),
                      ),
                      SizedBox(height: 8.spMin),
                      Text(
                        'Create a separate account to try the real onboarding. '
                        'Use a new made-up address ending in @email.test and a '
                        'password you only use here (at least 6 characters). '
                        'No verification email is needed. Your usual account '
                        'will stay unchanged. Keep these details to sign in again.',
                        style: TextStyle(fontSize: 14.spMin, height: 1.4),
                      ),
                      SizedBox(height: 20.spMin),
                    ],
                    Text(
                      _isRegister ? 'Create your account' : 'Welcome back',
                      style: TextStyle(
                        fontSize: 24.spMin,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    SizedBox(height: 6.spMin),
                    Text(
                      _isRegister
                          ? 'Sign up with your email to get started.'
                          : 'Sign in with your email and password.',
                      style: TextStyle(
                        fontSize: 14.spMin,
                        color: AppColors.grey,
                      ),
                    ),
                    SizedBox(height: 24.spMin),
                    TextFormField(
                      controller: _emailController,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autocorrect: false,
                      decoration: _fieldDecoration('Email', Icons.mail_outline),
                      validator: (value) {
                        final v = value?.trim() ?? '';
                        if (v.isEmpty) return 'Enter your email';
                        if (!v.contains('@') || !v.contains('.')) {
                          return 'Enter a valid email';
                        }
                        return null;
                      },
                    ),
                    SizedBox(height: 14.spMin),
                    TextFormField(
                      controller: _passwordController,
                      obscureText: _obscure,
                      textInputAction: TextInputAction.done,
                      onFieldSubmitted: (_) => _submit(),
                      decoration:
                          _fieldDecoration(
                            'Password',
                            Icons.lock_outline,
                          ).copyWith(
                            suffixIcon: IconButton(
                              icon: Icon(
                                _obscure
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                                size: 20.spMin,
                              ),
                              onPressed: () =>
                                  setState(() => _obscure = !_obscure),
                            ),
                          ),
                      validator: (value) {
                        final v = value ?? '';
                        if (v.isEmpty) return 'Enter your password';
                        if (_isRegister && v.length < 6) {
                          return 'Use at least 6 characters';
                        }
                        return null;
                      },
                    ),
                    if (!_isRegister && !widget.testOnly) ...[
                      SizedBox(height: 8.spMin),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: isLoading
                              ? null
                              : () => context.push(ForgotPasswordScreen.route),
                          child: Text(
                            'Forgot password?',
                            style: TextStyle(
                              fontSize: 13.spMin,
                              color: AppColors.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                    SizedBox(height: 24.spMin),
                    SizedBox(
                      height: 52.spMin,
                      child: ElevatedButton(
                        onPressed: isLoading ? null : _submit,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: AppColors.white,
                          elevation: 2,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14.r),
                          ),
                        ),
                        child: isLoading
                            ? SizedBox(
                                width: 22.spMin,
                                height: 22.spMin,
                                child: const CircularProgressIndicator(
                                  color: Colors.white,
                                  strokeWidth: 2.5,
                                ),
                              )
                            : Text(
                                _isRegister ? 'Create account' : 'Sign in',
                                style: TextStyle(
                                  fontSize: 16.spMin,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                      ),
                    ),
                    SizedBox(height: 16.spMin),
                    TextButton(
                      onPressed: isLoading
                          ? null
                          : () => setState(() => _isRegister = !_isRegister),
                      child: Text(
                        _isRegister
                            ? 'Already have an account? Sign in'
                            : "Don't have an account? Create one",
                        style: TextStyle(
                          fontSize: 14.spMin,
                          color: AppColors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (widget.testOnly)
                      TextButton(onPressed: _back, child: const Text('Cancel')),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _fieldDecoration(final String label, final IconData icon) {
    return InputDecoration(
      labelText: label,
      prefixIcon: Icon(icon, size: 20.spMin),
      filled: true,
      fillColor: Colors.white,
      contentPadding: EdgeInsets.symmetric(
        horizontal: 16.spMin,
        vertical: 16.spMin,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14.r),
        borderSide: BorderSide(color: AppColors.lightGrey),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14.r),
        borderSide: BorderSide(color: AppColors.lightGrey),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14.r),
        borderSide: BorderSide(color: AppColors.primary, width: 1.5),
      ),
    );
  }
}

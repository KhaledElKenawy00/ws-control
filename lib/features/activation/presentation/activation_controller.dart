import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers.dart';
import '../data/activation_repository.dart';

final activationRepositoryProvider = Provider<ActivationRepository>((ref) =>
    ActivationRepository(ref.read(apiClientProvider), ref.read(secureStorageProvider)));

class ActivationState {
  ActivationState({this.loading = false, this.error});
  final bool loading;
  final String? error;
  ActivationState copyWith({bool? loading, String? error}) =>
      ActivationState(loading: loading ?? this.loading, error: error);
}

class ActivationController extends Notifier<ActivationState> {
  @override
  ActivationState build() => ActivationState();

  ActivationRepository get _repo => ref.read(activationRepositoryProvider);

  Future<bool> activate(String code) async {
    state = state.copyWith(loading: true, error: null);
    try {
      await _repo.activate(code);
      state = state.copyWith(loading: false);
      return true;
    } catch (e) {
      state = state.copyWith(loading: false, error: e.toString());
      return false;
    }
  }
}

final activationControllerProvider =
    NotifierProvider<ActivationController, ActivationState>(ActivationController.new);

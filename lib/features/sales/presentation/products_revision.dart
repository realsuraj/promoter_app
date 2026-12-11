import 'package:flutter_bloc/flutter_bloc.dart';

class ProductsRevisionCubit extends Cubit<int> {
  ProductsRevisionCubit() : super(0);

  void increment() => emit(state + 1);
}

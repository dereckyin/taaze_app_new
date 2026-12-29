import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:my_app/models/book.dart';
import 'package:my_app/providers/cart_provider.dart';
import 'package:my_app/screens/book_detail_screen.dart';
import 'package:my_app/utils/product_copy.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const usedId = '11310687791';
const newId = '11100876604';

Map<String, dynamic> detail(String id, String sale, String flag) => {
      'book_data': {
        'prodId': id,
        'orgProdId': newId,
        'orgFlg': flag,
        'titleMain': '原子習慣',
        'listPrice': '330',
        'salePrice': sale,
        'saleDisc': '95',
        'outOfPrint': flag == 'C' ? 'Y' : 'N',
        'mcName': flag == 'C' ? '' : '新書活動',
      },
    };

Book book(String id, {String? kind, double price = 200}) => Book.fromJson({
      'id': id,
      'orgProdId': newId,
      'title': '原子習慣',
      'price': price,
      'salePrice': price,
      'productKind': kind,
    }).copyWith(imageUrl: '');

Future<CartProvider> open(
  WidgetTester tester,
  Book b,
  Map<String, Object> products,
) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final cart = CartProvider();
  final client = MockClient((req) async {
    if (req.url.path.startsWith('/product/')) {
      final body = products[req.url.pathSegments.last] ?? [];
      return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
    }
    return http.Response('{}', 404);
  });
  await http.runWithClient(() async {
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: cart,
      child: MaterialApp(home: BookDetailScreen(book: b)),
    ));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }, () => client);
  return cart;
}

void main() {
  final products = <String, Object>{
    usedId: detail(usedId, '241', 'C'),
    newId: detail(newId, '260', 'A'),
  };

  test('copy kinds come from the product id', () {
    expect(copyKindFromId(usedId, newId), 'used');
    expect(copyKindFromId('11200000001', newId), 'returned');
    expect(copyKindFromId(newId, newId), isNull);
    expect(productDetailId(usedId, newId), usedId);
    expect(productDetailId('5', newId), newId);
  });

  for (final kind in ['used', null]) {
    testWidgets('used copy shows its own price (kind: $kind)', (tester) async {
      final cart = await open(tester, book(usedId, kind: kind), products);
      expect(find.text('二手書'), findsOneWidget);
      expect(find.text('二手價 NT\$ 241'), findsOneWidget);
      expect(find.textContaining('260'), findsNothing);
      expect(find.text('新書活動'), findsNothing);

      await tester.tap(find.text('加入購物車'));
      await tester.pump();
      expect(cart.items.single.book.id, usedId);
      expect(cart.items.single.book.price, 241);
    });
  }

  testWidgets('missing copy data keeps the listed price', (tester) async {
    await open(tester, book(usedId, kind: 'used'), {newId: products[newId]!});
    expect(find.text('二手價 NT\$ 200'), findsOneWidget);
    expect(find.textContaining('260'), findsNothing);
  });

  testWidgets('new book is unchanged', (tester) async {
    await open(tester, book(newId, kind: 'new'), products);
    expect(find.text('優惠價 NT\$ 260'), findsOneWidget);
    expect(find.text('新書活動'), findsOneWidget);
    expect(find.text('二手書'), findsNothing);
  });
}

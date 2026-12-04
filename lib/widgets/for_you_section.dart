import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/book.dart';
import '../providers/auth_provider.dart';
import '../screens/book_detail_screen.dart';
import '../services/search_service.dart';
import 'book_card.dart';

/// 登入後依購買興趣推薦。沒有購買紀錄時不佔版面。
class ForYouSection extends StatefulWidget {
  const ForYouSection({super.key});

  @override
  State<ForYouSection> createState() => _ForYouSectionState();
}

class _ForYouSectionState extends State<ForYouSection> {
  String? _loadedToken;
  List<Book> _books = [];

  void _scheduleLoad(String? token) {
    final next = (token == null || token.isEmpty) ? null : token;
    if (next == null) {
      if (_loadedToken != null || _books.isNotEmpty) {
        _loadedToken = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _books = []);
        });
      }
      return;
    }
    if (_loadedToken == next) return;
    _loadedToken = next;
    final requested = next;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final books = await SearchService.forYou(authToken: requested);
      if (!mounted || _loadedToken != requested) return;
      setState(() => _books = books);
    });
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    _scheduleLoad(auth.isAuthenticated ? auth.authToken : null);
    if (_books.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text('為你推薦', style: Theme.of(context).textTheme.headlineSmall),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 280,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: _books.length,
            itemBuilder: (context, index) {
              final book = _books[index];
              return Container(
                width: 160,
                margin: const EdgeInsets.only(right: 12),
                child: BookCard(
                  book: book,
                  showAddToCartButton: false,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => BookDetailScreen(book: book),
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/book.dart';
import '../providers/auth_provider.dart';
import '../screens/book_detail_screen.dart';
import '../services/search_service.dart';
import 'book_card.dart';
import 'stable_section_slot.dart';

/// 登入後依購買興趣推薦。沒有購買紀錄時不佔版面。
class ForYouSection extends StatefulWidget {
  const ForYouSection({super.key});

  @override
  State<ForYouSection> createState() => _ForYouSectionState();
}

class _ForYouSectionState extends State<ForYouSection> {
  String? _loadedToken;
  List<Book> _books = [];
  bool _loading = false;

  void _scheduleLoad(String? token) {
    final next = (token == null || token.isEmpty) ? null : token;
    if (next == null) {
      if (_loadedToken != null || _books.isNotEmpty || _loading) {
        _loadedToken = null;
        _loading = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _books = []);
        });
      }
      return;
    }
    if (_loadedToken == next) return;
    _loadedToken = next;
    _loading = true;
    final requested = next;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final books = await SearchService.forYou(authToken: requested);
      if (!mounted || _loadedToken != requested) return;
      setState(() {
        _books = books;
        _loading = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    _scheduleLoad(auth.isAuthenticated ? auth.authToken : null);
    if (!auth.isAuthenticated) return const SizedBox.shrink();

    return StableSectionSlot(
      loading: _loading,
      hasItems: _books.isNotEmpty,
      placeholder: _placeholder(context),
      child: Column(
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
      ),
    );
  }

  Widget _placeholder(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(
            '為你推薦',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
        ),
        const SizedBox(height: 12),
        const SizedBox(
          height: 280,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: NeverScrollableScrollPhysics(),
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                _ForYouSkeletonCard(),
                SizedBox(width: 12),
                _ForYouSkeletonCard(),
                SizedBox(width: 12),
                _ForYouSkeletonCard(),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }
}

class _ForYouSkeletonCard extends StatelessWidget {
  const _ForYouSkeletonCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 160,
      height: 280,
      decoration: BoxDecoration(
        color: const Color(0xFFF3F3F3),
        borderRadius: BorderRadius.circular(4),
      ),
    );
  }
}

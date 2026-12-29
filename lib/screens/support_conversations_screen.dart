import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/support.dart';
import '../providers/auth_provider.dart';
import '../providers/support_provider.dart';
import '../widgets/session_watcher.dart';
import 'support_chat_screen.dart';

class SupportConversationsScreen extends StatefulWidget {
  /// When true, render body only (used inside MessagesHubScreen).
  final bool embedded;

  const SupportConversationsScreen({
    super.key,
    this.embedded = false,
  });

  @override
  State<SupportConversationsScreen> createState() =>
      _SupportConversationsScreenState();
}

class _SupportConversationsScreenState
    extends State<SupportConversationsScreen> {
  late final AuthProvider _auth;
  late bool _hadToken;

  bool get _hasToken => (_auth.authToken ?? '').isNotEmpty;

  @override
  void initState() {
    super.initState();
    _auth = context.read<AuthProvider>();
    _hadToken = _hasToken;
    _auth.addListener(_onAuthChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _auth.removeListener(_onAuthChanged);
    super.dispose();
  }

  void _onAuthChanged() {
    final signedIn = !_hadToken && _hasToken;
    _hadToken = _hasToken;
    if (signedIn) _load();
  }

  // 未登入時由畫面內的登入按鈕處理，避免 App 啟動就跳出登入頁。
  Future<void> _load() async {
    if (!mounted) return;
    final token = await _auth.tokenForApi();
    if (token == null || !mounted) return;
    await context.read<SupportProvider>().refreshConversations(token);
  }

  Future<void> _startChat() async {
    var token = await _auth.tokenForApi();
    if (!mounted) return;
    token ??= await promptRelogin(context);
    if (token == null || !mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const SupportChatScreen(conversationId: null),
      ),
    );
    await _load();
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'pending':
        return '待回覆';
      case 'closed':
        return '已關閉';
      default:
        return '處理中';
    }
  }

  String _titleFor(SupportConversation conversation) {
    final preview = conversation.lastMessagePreview?.trim();
    if (preview != null && preview.isNotEmpty) {
      return preview.length > 28 ? '${preview.substring(0, 28)}…' : preview;
    }
    final subject = conversation.subject.trim();
    if (subject.isNotEmpty) return subject;
    return '客服對話 #${conversation.convId}';
  }

  @override
  Widget build(BuildContext context) {
    final signedIn =
        (context.watch<AuthProvider>().authToken ?? '').isNotEmpty;
    final body = !signedIn
        ? LoginRequiredView(
            message: '登入後即可聯絡客服',
            onLogin: () => promptRelogin(context),
          )
        : Consumer<SupportProvider>(
      builder: (context, provider, _) {
        if (provider.loadingList && provider.conversations.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }
        if (provider.error != null && provider.conversations.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(provider.error!, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _load, child: const Text('重試')),
                ],
              ),
            ),
          );
        }
        if (provider.conversations.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.chat_bubble_outline,
                  size: 40,
                  color: Colors.grey[350],
                ),
                const SizedBox(height: 12),
                Text(
                  '尚無客服對話',
                  style: TextStyle(color: Colors.grey[600]),
                ),
              ],
            ),
          );
        }

        return RefreshIndicator(
          onRefresh: _load,
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
            itemCount: provider.conversations.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final conv = provider.conversations[index];
              return _ConversationTile(
                title: _titleFor(conv),
                conversation: conv,
                statusLabel: _statusLabel(conv.status),
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          SupportChatScreen(conversationId: conv.convId),
                    ),
                  );
                  await _load();
                },
              );
            },
          ),
        );
      },
    );

    final fab = FloatingActionButton.extended(
      onPressed: _startChat,
      icon: const Icon(Icons.chat_bubble_outline),
      label: const Text('開始對話'),
      heroTag: widget.embedded ? 'support_fab_embedded' : 'support_fab',
    );

    if (widget.embedded) {
      return Stack(
        children: [
          body,
          if (signedIn)
            Positioned(
              right: 16,
              bottom: 16,
              child: fab,
            ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('聯絡客服'),
        backgroundColor: Theme.of(context).colorScheme.primary,
        foregroundColor: Colors.white,
      ),
      floatingActionButton: signedIn ? fab : null,
      body: body,
    );
  }
}

class _ConversationTile extends StatelessWidget {
  final String title;
  final SupportConversation conversation;
  final String statusLabel;
  final VoidCallback onTap;

  const _ConversationTile({
    required this.title,
    required this.conversation,
    required this.statusLabel,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        onTap: onTap,
        leading: CircleAvatar(
          backgroundColor:
              Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
          child: Icon(
            Icons.chat_bubble_outline,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
        title: Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight:
                      conversation.hasUnread ? FontWeight.bold : FontWeight.w500,
                ),
              ),
            ),
            if (conversation.hasUnread)
              Container(
                margin: const EdgeInsets.only(left: 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.red,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${conversation.unreadCustomer}',
                  style: const TextStyle(color: Colors.white, fontSize: 11),
                ),
              ),
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 4),
            if (conversation.isHumanQueue || conversation.isHighPriority)
              Text(
                [
                  if (conversation.isHumanQueue) '人工佇列',
                  if (conversation.isHighPriority) '高優先',
                ].join(' · '),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              )
            else if (conversation.category != null &&
                conversation.category!.isNotEmpty)
              Text(
                '分類：${conversation.category}',
                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              ),
            Text(
              statusLabel,
              style: TextStyle(fontSize: 12, color: Colors.grey[600]),
            ),
          ],
        ),
      ),
    );
  }
}

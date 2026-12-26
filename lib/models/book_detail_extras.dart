class RankTag {
  final String pkNo;
  final String name;
  final String? seqId;

  const RankTag({
    required this.pkNo,
    required this.name,
    this.seqId,
  });

  factory RankTag.fromJson(Map<String, dynamic> json) {
    return RankTag(
      pkNo: (json['pkNo'] ?? json['pk_no'] ?? '').toString(),
      name: (json['name'] ?? json['tag_name'] ?? '').toString(),
      seqId: json['seqId']?.toString() ?? json['seq_id']?.toString(),
    );
  }

  String listUrl(String orgProdId) {
    final seq = (seqId == null || seqId!.isEmpty) ? '' : '&seq=$seqId';
    return 'https://www.taaze.tw/rwd_listViewC.html?t=11&k=03&d=00&c=00&l=0&a=01&p=$pkNo&pid=$orgProdId$seq';
  }
}

class BookComment {
  final String id;
  final String nickName;
  final String content;
  final String? createdAt;
  final int stars;

  const BookComment({
    required this.id,
    required this.nickName,
    required this.content,
    this.createdAt,
    this.stars = 0,
  });

  factory BookComment.fromApi(Map<String, dynamic> json) {
    return BookComment(
      id: (json['id'] ?? json['pk_no'] ?? '').toString(),
      nickName: (json['nickName'] ?? json['nick_name'] ?? '讀者').toString(),
      content: (json['content'] ?? '').toString(),
      createdAt: json['createdAt']?.toString() ?? json['crt_time']?.toString(),
      stars: int.tryParse('${json['stars'] ?? 0}') ?? 0,
    );
  }
}

class BookCommentPage {
  final int total;
  final int page;
  final List<BookComment> items;

  const BookCommentPage({
    required this.total,
    required this.page,
    required this.items,
  });
}

import '../l10n/s.dart';

/// 搜索范围类型（用于用户内容页面）
enum SearchInType {
  /// 书签
  bookmarks('bookmarks'),

  /// 用户创建的话题
  created('created'),

  /// 浏览过的
  seen('seen');

  final String value;
  const SearchInType(this.value);

  String get label {
    switch (this) {
      case SearchInType.bookmarks:
        return S.current.search_filterBookmarks;
      case SearchInType.created:
        return S.current.search_filterCreated;
      case SearchInType.seen:
        return S.current.search_filterSeen;
    }
  }
}

/// 高级搜索过滤参数（对齐 NodeSeek `/search?q=&category=` 真实能力）
class SearchFilter {
  /// 分类 ID
  final int? categoryId;

  /// 分类 slug
  final String? categorySlug;

  /// 分类名称（用于显示）
  final String? categoryName;

  /// 父分类 slug
  final String? parentCategorySlug;

  /// 搜索范围类型（用于用户内容页面）
  final SearchInType? inType;

  const SearchFilter({
    this.categoryId,
    this.categorySlug,
    this.categoryName,
    this.parentCategorySlug,
    this.inType,
  });

  /// 检查是否为空（没有任何过滤条件）
  bool get isEmpty => categoryId == null;

  /// 检查是否有过滤条件
  bool get isNotEmpty => !isEmpty;

  /// 获取激活的过滤条件数量（不包括 inType）
  int get activeFilterCount => categoryId != null ? 1 : 0;

  /// 复制并修改
  SearchFilter copyWith({
    int? categoryId,
    String? categorySlug,
    String? categoryName,
    String? parentCategorySlug,
    SearchInType? inType,
    bool clearCategory = false,
  }) {
    return SearchFilter(
      categoryId: clearCategory ? null : (categoryId ?? this.categoryId),
      categorySlug: clearCategory ? null : (categorySlug ?? this.categorySlug),
      categoryName: clearCategory ? null : (categoryName ?? this.categoryName),
      parentCategorySlug: clearCategory
          ? null
          : (parentCategorySlug ?? this.parentCategorySlug),
      inType: inType ?? this.inType,
    );
  }

  /// 清除所有过滤条件（保留 inType）
  SearchFilter clear() {
    return SearchFilter(inType: inType);
  }

  /// 转换为搜索查询字符串
  /// 例如：#tech
  String toQueryString() {
    final parts = <String>[];

    // 搜索范围
    if (inType != null) {
      parts.add('in:${inType!.value}');
    }

    // 分类
    if (categorySlug != null) {
      if (parentCategorySlug != null) {
        parts.add('#$parentCategorySlug:$categorySlug');
      } else {
        parts.add('#$categorySlug');
      }
    }

    return parts.join(' ');
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SearchFilter &&
          categoryId == other.categoryId &&
          categorySlug == other.categorySlug &&
          inType == other.inType;

  @override
  int get hashCode => Object.hash(categoryId, categorySlug, inType);

  @override
  String toString() {
    return 'SearchFilter(categoryId: $categoryId, categorySlug: $categorySlug, inType: $inType)';
  }
}

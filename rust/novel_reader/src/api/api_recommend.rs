//! 书库首页「为你推荐」：本地与节点共用的内容相似度排序、分页与缓存。
//!
//! 打分只使用书库元数据里稳定存在的信号：标签（IDF 加权 Jaccard）、同作者、
//! 同文件夹（按文件夹规模降权）、标题字符 bigram Dice。倒排索引懒构建，并且只随
//! 结构性字段（标签/作者/文件夹/标题/增删书）变化重建；阅读进度只让排序结果缓存
//! 失效，不触发索引重建，避免翻页写进度打断倒排索引。

use serde::{Deserialize, Serialize};
use std::collections::hash_map::DefaultHasher;
use std::collections::HashMap;
use std::hash::{Hash, Hasher};
use std::sync::{Mutex, OnceLock};

use super::{get_library, library_revision, library_structure_revision};
use crate::types::NovelMetadata;

/// 参与打分的最近阅读种子数量上限。
const MAX_SEEDS: usize = 20;
/// 种子权重衰减半衰期（按最近阅读排名）。
const SEED_DECAY: f32 = 8.0;
/// 各项特征的权重：标签是主信号，标题只做轻量补充。
const W_TAG: f32 = 1.0;
const W_AUTHOR: f32 = 0.8;
const W_FOLDER: f32 = 0.5;
const W_TITLE: f32 = 0.35;
/// 已读完书籍的降权系数（仍保留，但排到未读完之后）。
const FINISHED_PROGRESS: f32 = 0.98;
const FINISHED_DOWNWEIGHT: f32 = 0.35;
/// 单次请求条数上限，避免节点接口被放大成整库返回。
pub const MAX_RECOMMEND_LIMIT: usize = 50;
/// 排序配置版本：打分公式变化时递增，确保旧缓存不会复用。
const RECOMMENDATION_CONFIG_VERSION: u32 = 1;

/// 单条推荐结果。
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct RecommendedNovel {
    pub novel_id: String,
    pub score: f32,
    pub reason: String,
}

/// 推荐分页结果（FFI 与节点 action 共用同一 JSON 结构）。
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct RecommendationPage {
    pub items: Vec<RecommendedNovel>,
    pub offset: usize,
    pub limit: usize,
    pub total: usize,
    pub has_more: bool,
}

/// 结构化索引：只包含倒排/候选检索需要的字段，与书库当前顺序对齐。
struct IndexedBook {
    tag_ids: Vec<u32>,
    tag_idf_sum: f32,
    author: Option<String>,
    folder_id: Option<String>,
    folder_weight: f32,
    title_grams: Vec<u64>,
}

struct RecommendationIndex {
    structure_revision: u64,
    books: Vec<IndexedBook>,
    tag_names: Vec<String>,
    tag_idf: Vec<f32>,
    tag_postings: Vec<Vec<u32>>,
    author_postings: HashMap<String, Vec<u32>>,
    folder_postings: HashMap<String, Vec<u32>>,
    title_postings: HashMap<u64, Vec<u32>>,
}

struct Seed {
    weight: f32,
    tag_ids: Vec<u32>,
    tag_idf_sum: f32,
    author: Option<String>,
    folder_id: Option<String>,
    title_grams: Vec<u64>,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
struct RankingKey {
    library_revision: u64,
    seed_signature: u64,
}

struct CachedRanking {
    key: RankingKey,
    items: Vec<RecommendedNovel>,
}

/// 按书库版本缓存最近阅读种子及其签名，避免每次推荐请求都扫描 10 万条元数据。
#[derive(Clone)]
struct CachedSeeds {
    library_revision: u64,
    indices: Vec<usize>,
    signature: u64,
}

/// 单个全局缓存状态：倒排索引 + 最近一次完整排序结果 + 种子缓存（均为固定单条，避免无界增长）。
#[derive(Default)]
struct RecommendationState {
    index: Option<RecommendationIndex>,
    ranking: Option<CachedRanking>,
    seeds: Option<CachedSeeds>,
}

static RECOMMENDATION_STATE: OnceLock<Mutex<RecommendationState>> = OnceLock::new();

fn recommendation_state() -> &'static Mutex<RecommendationState> {
    RECOMMENDATION_STATE.get_or_init(|| Mutex::new(RecommendationState::default()))
}

/// 获取指定 offset/limit 的推荐分页。
pub fn get_novel_recommendations_page(
    offset: usize,
    limit: usize,
) -> Result<RecommendationPage, String> {
    let library = get_library().lock().map_err(|e| e.to_string())?;
    let revision = library_revision();
    let structure_revision = library_structure_revision();
    let mut state = recommendation_state()
        .lock()
        .map_err(|e| format!("获取推荐缓存失败: {}", e))?;
    // 种子列表与签名只随书库 revision 变化，命中缓存时无需再扫描整库元数据。
    if state
        .seeds
        .as_ref()
        .is_none_or(|cached| cached.library_revision != revision)
    {
        let indices = collect_seed_indices(&library);
        let signature = if indices.is_empty() {
            0
        } else {
            seed_signature(&library, &indices)
        };
        state.seeds = Some(CachedSeeds {
            library_revision: revision,
            indices,
            signature,
        });
    }
    let seeds = state.seeds.clone();
    Ok(recommend_page_with_state_seeded(
        &library,
        offset,
        limit,
        &mut state,
        revision,
        structure_revision,
        seeds.as_ref(),
    ))
}

/// 将分页结果序列化为 JSON（FFI 返回给 Dart）。
pub fn get_novel_recommendations_json(offset: usize, limit: usize) -> Result<String, String> {
    let page = get_novel_recommendations_page(offset, limit)?;
    serde_json::to_string(&page).map_err(|e| format!("序列化推荐结果失败: {}", e))
}

/// 测试用：清空推荐缓存，避免不同用例之间共享全局排序结果。
#[cfg(test)]
pub(crate) fn reset_recommendation_cache() {
    if let Ok(mut state) = recommendation_state().lock() {
        *state = RecommendationState::default();
    }
}

/// 在给定缓存状态下计算推荐分页：校验限制、选种子、按需重建索引与排序。
#[cfg(test)]
fn recommend_page_with_state(
    library: &[NovelMetadata],
    offset: usize,
    limit: usize,
    state: &mut RecommendationState,
    library_revision: u64,
    structure_revision: u64,
) -> RecommendationPage {
    recommend_page_with_state_seeded(
        library,
        offset,
        limit,
        state,
        library_revision,
        structure_revision,
        None,
    )
}

/// 带可选种子缓存的推荐分页实现；None 时按传入书库现场计算种子。
fn recommend_page_with_state_seeded(
    library: &[NovelMetadata],
    offset: usize,
    limit: usize,
    state: &mut RecommendationState,
    library_revision: u64,
    structure_revision: u64,
    cached_seeds: Option<&CachedSeeds>,
) -> RecommendationPage {
    let limit = limit.clamp(1, MAX_RECOMMEND_LIMIT);
    if library.is_empty() {
        return empty_page(offset, limit);
    }

    let (seed_indices, seed_signature) = match cached_seeds {
        Some(cached) => (cached.indices.clone(), cached.signature),
        None => {
            let indices = collect_seed_indices(library);
            let signature = if indices.is_empty() {
                0
            } else {
                seed_signature(library, &indices)
            };
            (indices, signature)
        }
    };
    if seed_indices.is_empty() {
        // 没有阅读历史时清掉旧排序缓存：即使库没动，重新读一本后也要立即重新算。
        state.ranking = None;
        return empty_page(offset, limit);
    }
    let key = RankingKey {
        library_revision,
        seed_signature,
    };

    ensure_index(state, library, structure_revision);

    if state.ranking.as_ref().map(|cached| cached.key) != Some(key) {
        let items = {
            let index = state
                .index
                .as_ref()
                .expect("ensure_index 之后索引必然存在");
            compute_ranking(library, index, &seed_indices)
        };
        state.ranking = Some(CachedRanking { key, items });
    }

    let ranking = &state
        .ranking
        .as_ref()
        .expect("排序缓存必然存在")
        .items;
    let total = ranking.len();
    if offset >= total {
        return RecommendationPage {
            items: Vec::new(),
            offset,
            limit,
            total,
            has_more: false,
        };
    }
    let end = offset.saturating_add(limit).min(total);
    let items = ranking[offset..end].to_vec();
    RecommendationPage {
        items,
        offset,
        limit,
        total,
        has_more: end < total,
    }
}

/// 构造空推荐页，保留请求的 offset 与 limit。
fn empty_page(offset: usize, limit: usize) -> RecommendationPage {
    RecommendationPage {
        items: Vec::new(),
        offset,
        limit,
        total: 0,
        has_more: false,
    }
}

/// 按最近阅读时间倒序选种子；同一时间用 id 保证顺序稳定。
fn collect_seed_indices(library: &[NovelMetadata]) -> Vec<usize> {
    let mut seeds: Vec<usize> = library
        .iter()
        .enumerate()
        .filter(|(_, novel)| novel.last_read_at.is_some())
        .map(|(idx, _)| idx)
        .collect();
    seeds.sort_by(|&a, &b| {
        let a_time = library[a].last_read_at.expect("已过滤非空");
        let b_time = library[b].last_read_at.expect("已过滤非空");
        b_time
            .cmp(&a_time)
            .then_with(|| library[a].id.cmp(&library[b].id))
    });
    seeds.truncate(MAX_SEEDS);
    seeds
}

/// 计算种子签名（配置版本 + 种子 id 与最近阅读时间），用于判断排序缓存是否失效。
fn seed_signature(library: &[NovelMetadata], seeds: &[usize]) -> u64 {
    let mut hasher = DefaultHasher::new();
    RECOMMENDATION_CONFIG_VERSION.hash(&mut hasher);
    seeds.len().hash(&mut hasher);
    for &idx in seeds {
        let novel = &library[idx];
        novel.id.hash(&mut hasher);
        novel
            .last_read_at
            .map(|time| time.timestamp_millis())
            .hash(&mut hasher);
    }
    hasher.finish()
}

/// 结构版本或书籍数量变化时重建倒排索引，否则复用现有索引。
fn ensure_index(
    state: &mut RecommendationState,
    library: &[NovelMetadata],
    structure_revision: u64,
) {
    let needs_rebuild = state.index.as_ref().is_none_or(|index| {
        index.structure_revision != structure_revision || index.books.len() != library.len()
    });
    if needs_rebuild {
        state.index = Some(build_index(library, structure_revision));
    }
}

/// 根据书库快照构建标签/作者/文件夹/标题倒排索引及标签 IDF 权重。
fn build_index(library: &[NovelMetadata], structure_revision: u64) -> RecommendationIndex {
    let mut tag_ids: HashMap<String, u32> = HashMap::new();
    let mut tag_names: Vec<String> = Vec::new();
    let mut tag_df: Vec<u32> = Vec::new();
    let mut tag_postings: Vec<Vec<u32>> = Vec::new();
    let mut author_postings: HashMap<String, Vec<u32>> = HashMap::new();
    let mut folder_postings: HashMap<String, Vec<u32>> = HashMap::new();
    let mut title_postings: HashMap<u64, Vec<u32>> = HashMap::new();
    let mut books: Vec<IndexedBook> = Vec::with_capacity(library.len());

    for (idx, novel) in library.iter().enumerate() {
        let book_idx = idx as u32;
        let mut ids: Vec<u32> = Vec::new();
        for tag in &novel.tags {
            let display = tag.trim();
            let key = display.to_lowercase();
            if key.is_empty() {
                continue;
            }
            let tag_id = if let Some(&existing) = tag_ids.get(&key) {
                existing
            } else {
                let new_id = tag_names.len() as u32;
                tag_names.push(display.to_string());
                tag_df.push(0);
                tag_postings.push(Vec::new());
                tag_ids.insert(key, new_id);
                new_id
            };
            ids.push(tag_id);
        }
        ids.sort_unstable();
        ids.dedup();
        for &tag_id in &ids {
            let pos = tag_id as usize;
            tag_df[pos] = tag_df[pos].saturating_add(1);
            tag_postings[pos].push(book_idx);
        }

        let author = novel.author.as_deref().and_then(normalize_author);
        if let Some(author_key) = &author {
            author_postings
                .entry(author_key.clone())
                .or_default()
                .push(book_idx);
        }

        let folder_id = novel
            .folder_id
            .as_deref()
            .map(str::trim)
            .filter(|id| !id.is_empty())
            .map(str::to_string);
        if let Some(folder_key) = &folder_id {
            folder_postings
                .entry(folder_key.clone())
                .or_default()
                .push(book_idx);
        }

        let title_grams = title_bigrams(&novel.title);
        for &gram in &title_grams {
            title_postings.entry(gram).or_default().push(book_idx);
        }

        books.push(IndexedBook {
            tag_ids: ids,
            tag_idf_sum: 0.0,
            author,
            folder_id,
            folder_weight: 0.0,
            title_grams,
        });
    }

    // 标签 IDF：全库越少见的标签权重越高，避免「玄幻」这类大路货压过细分标签。
    let total = library.len().max(1) as f32;
    let tag_idf: Vec<f32> = tag_df
        .iter()
        .map(|&df| ((total + 1.0) / (df as f32 + 1.0)).ln() + 1.0)
        .collect();
    for book in &mut books {
        book.tag_idf_sum = book
            .tag_ids
            .iter()
            .map(|&tag_id| tag_idf[tag_id as usize])
            .sum();
        book.folder_weight = book
            .folder_id
            .as_ref()
            .and_then(|folder| folder_postings.get(folder))
            .map(|members| folder_weight(members.len()))
            .unwrap_or(0.0);
    }

    RecommendationIndex {
        structure_revision,
        books,
        tag_names,
        tag_idf,
        tag_postings,
        author_postings,
        folder_postings,
        title_postings,
    }
}

/// 归一化作者名（压缩空白并转小写），空作者返回 None。
fn normalize_author(raw: &str) -> Option<String> {
    let normalized = raw
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .to_lowercase();
    if normalized.is_empty() {
        None
    } else {
        Some(normalized)
    }
}

/// 同文件夹权重：夹内书越多信号越弱，避免「全部书籍」这类大合集主宰推荐。
fn folder_weight(member_count: usize) -> f32 {
    if member_count <= 1 {
        return 0.0;
    }
    let count = member_count as f32;
    1.0 / (1.0 + count.ln())
}

/// 标题归一化为字符 bigram：只保留字母数字（含中文），忽略标点与空白。
fn title_bigrams(title: &str) -> Vec<u64> {
    let chars: Vec<char> = title
        .chars()
        .filter(|c| c.is_alphanumeric())
        .flat_map(|c| c.to_lowercase())
        .collect();
    if chars.is_empty() {
        return Vec::new();
    }
    let mut grams: Vec<u64> = Vec::new();
    if chars.len() == 1 {
        grams.push(char_pair_gram(chars[0], '\0'));
    } else {
        for pair in chars.windows(2) {
            grams.push(char_pair_gram(pair[0], pair[1]));
        }
    }
    grams.sort_unstable();
    grams.dedup();
    grams
}

/// 将两个字符合并为 64 位 bigram 键，供标题倒排索引使用。
fn char_pair_gram(left: char, right: char) -> u64 {
    ((left as u32 as u64) << 32) | right as u32 as u64
}

/// 从种子命中的候选池计算各书综合得分、排序并生成推荐理由。
fn compute_ranking(
    library: &[NovelMetadata],
    index: &RecommendationIndex,
    seed_indices: &[usize],
) -> Vec<RecommendedNovel> {
    let seeds: Vec<Seed> = seed_indices
        .iter()
        .enumerate()
        .map(|(rank, &idx)| {
            let book = &index.books[idx];
            Seed {
                weight: 0.5_f32.powf(rank as f32 / SEED_DECAY),
                tag_ids: book.tag_ids.clone(),
                tag_idf_sum: book.tag_idf_sum,
                author: book.author.clone(),
                folder_id: book.folder_id.clone(),
                title_grams: book.title_grams.clone(),
            }
        })
        .collect();

    let mut is_seed = vec![false; library.len()];
    for &idx in seed_indices {
        is_seed[idx] = true;
    }

    // 候选只从种子命中的倒排桶里取，避免 10 万本全量两两比较。
    let mut seen = vec![false; library.len()];
    let mut candidates: Vec<u32> = Vec::new();
    for (rank, &seed_idx) in seed_indices.iter().enumerate() {
        let seed = &seeds[rank];
        for &tag_id in &seed.tag_ids {
            if let Some(postings) = index.tag_postings.get(tag_id as usize) {
                extend_candidates(postings, &mut seen, &mut candidates);
            }
        }
        if let Some(author) = &seed.author {
            if let Some(postings) = index.author_postings.get(author) {
                extend_candidates(postings, &mut seen, &mut candidates);
            }
        }
        if let Some(folder) = &seed.folder_id {
            if let Some(postings) = index.folder_postings.get(folder) {
                extend_candidates(postings, &mut seen, &mut candidates);
            }
        }
        let seed_grams = &index.books[seed_idx].title_grams;
        for &gram in seed_grams {
            if let Some(postings) = index.title_postings.get(&gram) {
                extend_candidates(postings, &mut seen, &mut candidates);
            }
        }
    }

    let mut ranked: Vec<RecommendedNovel> = Vec::with_capacity(candidates.len());
    for &candidate in &candidates {
        let candidate_idx = candidate as usize;
        if is_seed[candidate_idx] {
            continue;
        }
        let book = &index.books[candidate_idx];
        let mut tag_contrib = 0.0_f32;
        let mut author_contrib = 0.0_f32;
        let mut folder_contrib = 0.0_f32;
        let mut title_contrib = 0.0_f32;
        let mut best_tag_id: Option<u32> = None;
        let mut best_tag_contribution = 0.0_f32;

        for seed in &seeds {
            let (tag_sim, top_tag_id, top_tag_idf) = weighted_tag_jaccard(
                &seed.tag_ids,
                seed.tag_idf_sum,
                &book.tag_ids,
                book.tag_idf_sum,
                &index.tag_idf,
            );
            let tag_score = W_TAG * tag_sim * seed.weight;
            tag_contrib += tag_score;
            if let Some(tag_id) = top_tag_id {
                let candidate_weight = top_tag_idf * seed.weight;
                if candidate_weight > best_tag_contribution {
                    best_tag_contribution = candidate_weight;
                    best_tag_id = Some(tag_id);
                }
            }

            if seed.author.is_some() && seed.author == book.author {
                author_contrib += W_AUTHOR * seed.weight;
            }
            if seed.folder_id.is_some() && seed.folder_id == book.folder_id {
                folder_contrib += W_FOLDER * book.folder_weight * seed.weight;
            }
            let title_sim = bigram_dice(&seed.title_grams, &book.title_grams);
            title_contrib += W_TITLE * title_sim * seed.weight;
        }

        let mut score = tag_contrib + author_contrib + folder_contrib + title_contrib;
        if score <= 0.0 {
            continue;
        }
        if library[candidate_idx].progress >= FINISHED_PROGRESS {
            score *= FINISHED_DOWNWEIGHT;
        }
        let reason = pick_reason(
            tag_contrib,
            author_contrib,
            folder_contrib,
            title_contrib,
            best_tag_id,
            &index.tag_names,
        );
        ranked.push(RecommendedNovel {
            novel_id: library[candidate_idx].id.clone(),
            score,
            reason,
        });
    }

    ranked.sort_by(|a, b| {
        b.score
            .total_cmp(&a.score)
            .then_with(|| a.novel_id.cmp(&b.novel_id))
    });
    // 按书籍 ID 去重并保留首次出现顺序（分数降序、ID 升序），避免库内重复记录导致推荐重复。
    let mut seen_ids = std::collections::HashSet::new();
    ranked.retain(|item| seen_ids.insert(item.novel_id.clone()));
    ranked
}

/// 将倒排桶中的书籍下标去重加入候选列表。
fn extend_candidates(
    postings: &[u32],
    seen: &mut [bool],
    candidates: &mut Vec<u32>,
) {
    for &idx in postings {
        let pos = idx as usize;
        if pos < seen.len() && !seen[pos] {
            seen[pos] = true;
            candidates.push(idx);
        }
    }
}

/// 计算标签 IDF 加权 Jaccard 相似度，并返回贡献最大的标签及权重。
fn weighted_tag_jaccard(
    seed_tags: &[u32],
    seed_sum: f32,
    cand_tags: &[u32],
    cand_sum: f32,
    idf: &[f32],
) -> (f32, Option<u32>, f32) {
    if seed_tags.is_empty() || cand_tags.is_empty() {
        return (0.0, None, 0.0);
    }
    let (mut i, mut j) = (0usize, 0usize);
    let mut common = 0.0_f32;
    let mut top_tag = None;
    let mut top_idf = 0.0_f32;
    while i < seed_tags.len() && j < cand_tags.len() {
        let a = seed_tags[i];
        let b = cand_tags[j];
        if a == b {
            let weight = idf[a as usize];
            common += weight;
            if weight > top_idf {
                top_idf = weight;
                top_tag = Some(a);
            }
            i += 1;
            j += 1;
        } else if a < b {
            i += 1;
        } else {
            j += 1;
        }
    }
    let union = seed_sum + cand_sum - common;
    if union <= 0.0 || common <= 0.0 {
        return (0.0, None, 0.0);
    }
    (common / union, top_tag, top_idf)
}

/// 计算两个有序 bigram 集合的 Dice 相似度。
fn bigram_dice(left: &[u64], right: &[u64]) -> f32 {
    if left.is_empty() || right.is_empty() {
        return 0.0;
    }
    let (mut i, mut j, mut common) = (0usize, 0usize, 0usize);
    while i < left.len() && j < right.len() {
        if left[i] == right[j] {
            common += 1;
            i += 1;
            j += 1;
        } else if left[i] < right[j] {
            i += 1;
        } else {
            j += 1;
        }
    }
    if common == 0 {
        return 0.0;
    }
    (2.0 * common as f32) / (left.len() + right.len()) as f32
}

/// 按贡献最高的信号生成推荐理由文案。
fn pick_reason(
    tag: f32,
    author: f32,
    folder: f32,
    title: f32,
    best_tag_id: Option<u32>,
    tag_names: &[String],
) -> String {
    let mut kind = 0u8;
    let mut best = tag;
    if author > best {
        best = author;
        kind = 1;
    }
    if folder > best {
        best = folder;
        kind = 2;
    }
    if title > best {
        kind = 3;
    }
    match kind {
        0 => best_tag_id
            .and_then(|id| tag_names.get(id as usize))
            .map(|name| format!("相似标签：{}", name))
            .unwrap_or_else(|| "相似标签".to_string()),
        1 => "同作者".to_string(),
        2 => "同文件夹".to_string(),
        _ => "标题相似".to_string(),
    }
}


#[cfg(test)]
#[path = "api_recommend_tests.rs"]
mod tests;

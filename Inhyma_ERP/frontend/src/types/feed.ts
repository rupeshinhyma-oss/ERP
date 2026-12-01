/**
 * Inhyma ERP — Feed & Broadcast Messaging Types
 */

export const MAX_FEED_POST_TITLE_LENGTH = 255;
export const MAX_FEED_POST_CONTENT_LENGTH = 20000;
export const MAX_FEED_COMMENT_LENGTH = 5000;
export const MAX_DIRECT_MESSAGE_LENGTH = 5000;
export const MAX_FEED_MEDIA_PER_ITEM = 10;
export const MAX_FEED_ATTACHMENT_BYTES = 15 * 1024 * 1024;
export const MAX_FEED_VOICE_BYTES = 10 * 1024 * 1024;

export type FeedAudienceType = "ALL" | "SELECTED";
export type FeedPostStatus = "DRAFT" | "PUBLISHED" | "ARCHIVED";
export type FeedMediaKind = "ATTACHMENT" | "VOICE_NOTE";
export type FeedMediaScope = "POST" | "DIRECT_MESSAGE";

export interface FeedMediaItem {
  id: string;
  media_kind: FeedMediaKind;
  file_name: string;
  file_type: string;
  file_size: number;
  duration_seconds?: number | null;
  download_url: string;
  created_at?: string;
  /** Client-only instant local blob preview URL prior to submission */
  local_preview_url?: string;
}

export interface FeedAuthor {
  id: string;
  display_name: string;
  full_name?: string | null;
  email: string;
  employee_code?: string | null;
  profile_picture_url?: string | null;
}

export interface FeedRecipientUser {
  id: string;
  display_name: string;
  full_name?: string | null;
  email: string;
  employee_code?: string | null;
  department_name?: string | null;
}

export interface FeedRecipient {
  id?: string | null;
  recipient_id: string;
  display_name?: string | null;
  full_name?: string | null;
  email?: string | null;
  employee_code?: string | null;
  department_name?: string | null;
  recipient?: FeedRecipientUser | null;
}

export interface FeedDepartmentRead {
  department_id: string;
  name: string;
  code?: string | null;
}

export interface EligibleDepartment {
  id: string;
  name: string;
  code?: string | null;
  description?: string | null;
  member_count: number;
}

export type FeedReactionType = "LIKE" | "CELEBRATE" | "SUPPORT";

export interface FeedReactionCounts {
  like: number;
  celebrate: number;
  support: number;
  total: number;
}

export interface FeedReactionSummary {
  counts: FeedReactionCounts;
  user_reaction?: FeedReactionType | string | null;
}

export interface FeedComment {
  id: string;
  post_id: string;
  author_id: string;
  author: FeedAuthor;
  content: string;
  created_at: string;
  updated_at: string;
  is_author: boolean;
  can_delete: boolean;
}

export interface FeedCommentListResponse {
  items: FeedComment[];
  total: number;
  page?: number;
  page_size?: number;
  total_pages?: number;
  has_more?: boolean;
}

export interface FeedReader {
  user_id: string;
  display_name?: string | null;
  full_name: string;
  email?: string | null;
  employee_code?: string | null;
  read_at: string;
}

export interface FeedReadershipResponse {
  post_id: string;
  total_readers: number;
  readers: FeedReader[];
}

export interface FeedPost {
  id: string;
  author_id: string;
  author?: FeedAuthor | null;
  title?: string | null;
  content: string;
  audience_type: FeedAudienceType;
  status: FeedPostStatus;
  published_at?: string | null;
  created_at: string;
  updated_at: string;
  targeted_departments?: FeedDepartmentRead[];
  recipients: FeedRecipient[];
  attachments?: FeedMediaItem[];
  voice_notes?: FeedMediaItem[];
  is_author?: boolean;
  can_edit?: boolean;
  can_delete?: boolean;
  comments_count?: number;
  reactions_summary?: FeedReactionSummary;
  is_read?: boolean;
  read_count?: number | null;
}

export interface FeedPostListResponse {
  items: FeedPost[];
  total: number;
  page: number;
  page_size: number;
  total_pages: number;
  pages?: number;
}

export interface EligibleRecipient {
  id: string;
  display_name: string;
  full_name?: string | null;
  email: string;
  employee_code?: string | null;
  username?: string | null;
  department_name?: string | null;
}

export interface FeedPostCreatePayload {
  title?: string;
  content: string;
  audience_type: FeedAudienceType;
  status?: FeedPostStatus;
  department_ids?: string[];
  media_ids?: string[];
}

export interface FeedPostUpdatePayload {
  title?: string;
  content?: string;
  audience_type?: FeedAudienceType;
  status?: FeedPostStatus;
  department_ids?: string[];
  add_media_ids?: string[];
  remove_media_ids?: string[];
}

export interface ConversationParticipant {
  user_id: string;
  display_name?: string | null;
  full_name?: string | null;
  email?: string | null;
  employee_code?: string | null;
  department_name?: string | null;
  last_read_at?: string | null;
  unread_count?: number;
}

export interface DirectMessage {
  id: string;
  conversation_id: string;
  sender_id: string;
  sender?: FeedAuthor | null;
  sender_display_name?: string | null;
  sender_email?: string | null;
  content: string;
  attachments?: FeedMediaItem[];
  voice_notes?: FeedMediaItem[];
  is_edited: boolean;
  is_sender: boolean;
  created_at: string;
  updated_at?: string | null;
}

export interface Conversation {
  id: string;
  created_at: string;
  updated_at: string;
  participants: ConversationParticipant[];
  other_participant?: ConversationParticipant | null;
  last_message?: DirectMessage | null;
  last_message_at?: string | null;
  last_message_preview?: string | null;
  last_message_sender_id?: string | null;
  unread_count: number;
}

export interface ConversationListResponse {
  items: Conversation[];
  total: number;
}

export interface DirectMessageListResponse {
  items: DirectMessage[];
  total: number;
}

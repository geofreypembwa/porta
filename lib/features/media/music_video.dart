/// Audio's and Videos' one rule on a phone: a video kept in a folder that
/// also holds songs is a music video.
bool besideSongs(String? folder, Set<String> songFolders) =>
    folder != null && songFolders.contains(folder);

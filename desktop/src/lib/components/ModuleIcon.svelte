<script lang="ts">
  // Icône d'activité Moodle (équivalent de MoodleModule.symbol).
  import FileText from '@lucide/svelte/icons/file-text';
  import Folder from '@lucide/svelte/icons/folder';
  import Upload from '@lucide/svelte/icons/upload';
  import MessagesSquare from '@lucide/svelte/icons/messages-square';
  import Link from '@lucide/svelte/icons/link';
  import BookOpen from '@lucide/svelte/icons/book-open';
  import ListChecks from '@lucide/svelte/icons/list-checks';
  import AlignLeft from '@lucide/svelte/icons/align-left';
  import Square from '@lucide/svelte/icons/square-dashed';

  let { module, size = 14 }: { module: string; size?: number } = $props();
  const icons: Record<string, typeof FileText> = {
    resource: FileText,
    folder: Folder,
    assign: Upload,
    forum: MessagesSquare,
    url: Link,
    page: BookOpen,
    book: BookOpen,
    quiz: ListChecks,
    label: AlignLeft
  };
  const Icon = $derived(icons[module] ?? Square);
</script>

<Icon {size} />

import { fetchPosts, fetchPopularPosts } from "../_action/posts.action";
import HomePageClient from "./home-client";

export default async function HomePage({
  searchParams,
}: {
  searchParams: Promise<{ season?: string }>;
}) {
  const params = await searchParams;
  return (
    <HomePageClient
      fetchPosts={fetchPosts}
      fetchPopularPosts={fetchPopularPosts}
      initialSeason={params?.season}
    />
  );
}
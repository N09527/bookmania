package io.github.n09527.bookmania.testsource;

import androidx.preference.PreferenceScreen;
import androidx.preference.SwitchPreferenceCompat;
import eu.kanade.tachiyomi.source.ConfigurableSource;
import eu.kanade.tachiyomi.source.model.FilterList;
import eu.kanade.tachiyomi.source.model.MangasPage;
import eu.kanade.tachiyomi.source.model.Page;
import eu.kanade.tachiyomi.source.model.SChapter;
import eu.kanade.tachiyomi.source.model.SManga;
import eu.kanade.tachiyomi.source.online.HttpSource;
import java.io.IOException;
import java.io.UncheckedIOException;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import okhttp3.Request;
import okhttp3.Response;

/**
 * Bookmania's test extension (docs/extensions-and-sync/design.md, E-2 to E-4): a Tachiyomi source that reads fixed
 * test data from the test server of ios/Tools/test-extension (a local HTTPS server in the iOS workflow's simulator
 * job), never a real website. The server's address is the build's {@code BASE_URL}.
 *
 * The data are plain text, one record per line, fields separated by tabs:
 * <ul>
 *   <li>{@code /popular?page=N} and {@code /search?q=…&page=N}: {@code url title thumbnailUrl}, and a last line
 *       {@code next} when there is a next page;</li>
 *   <li>{@code /manga/ID}: {@code title author description status};</li>
 *   <li>{@code /chapters/ID}: {@code url name number dateUpload};</li>
 *   <li>{@code /pages/ID}: one image URL per line.</li>
 * </ul>
 *
 * It has one setting (E-3), a switch that makes the popular list show only its first work, so that the UI test sees a
 * change of a source's settings take effect.
 */
public class BookmaniaTestSource extends HttpSource implements ConfigurableSource {
    static final String BASE_URL = "https://127.0.0.1:8443";
    static final String FIRST_ONLY = "popular_first_only";

    @Override
    public void setupPreferenceScreen(PreferenceScreen screen) {
        SwitchPreferenceCompat firstOnly = new SwitchPreferenceCompat(screen.getContext());
        firstOnly.setKey(FIRST_ONLY);
        firstOnly.setTitle("Only the first popular work");
        firstOnly.setSummary("A setting of the test source");
        firstOnly.setDefaultValue(false);
        screen.addPreference(firstOnly);
    }

    @Override public String getName() { return "Bookmania Test"; }
    @Override public String getBaseUrl() { return BASE_URL; }
    @Override public String getLang() { return "en"; }
    @Override public boolean getSupportsLatest() { return false; }

    private Request get(String path) {
        return new Request.Builder().url(BASE_URL + path).headers(getHeaders()).build();
    }

    private static List<String[]> records(Response response) {
        try {
            List<String[]> lines = new ArrayList<>();
            for (String line : response.body().string().split("\n")) {
                if (!line.isEmpty()) lines.add(line.split("\t", -1));
            }
            return lines;
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }
    }

    private static MangasPage mangas(Response response) {
        List<SManga> mangas = new ArrayList<>();
        boolean next = false;
        for (String[] fields : records(response)) {
            if (fields.length == 1 && fields[0].equals("next")) {
                next = true;
                continue;
            }
            SManga manga = SManga.Companion.create();
            manga.setUrl(fields[0]);
            manga.setTitle(fields[1]);
            if (fields.length > 2 && !fields[2].isEmpty()) manga.setThumbnail_url(fields[2]);
            mangas.add(manga);
        }
        return new MangasPage(mangas, next);
    }

    @Override protected Request popularMangaRequest(int page) { return get("/popular?page=" + page); }
    @Override
    protected MangasPage popularMangaParse(Response response) {
        MangasPage page = mangas(response);
        if (!getSourcePreferences().getBoolean(FIRST_ONLY, false) || page.getMangas().size() <= 1) return page;
        return new MangasPage(new ArrayList<>(page.getMangas().subList(0, 1)), false);
    }

    @Override
    protected Request searchMangaRequest(int page, String query, FilterList filters) {
        return get("/search?q=" + URLEncoder.encode(query, StandardCharsets.UTF_8) + "&page=" + page);
    }

    @Override protected MangasPage searchMangaParse(Response response) { return mangas(response); }

    @Override
    public Request mangaDetailsRequest(SManga manga) { return get("/manga/" + manga.getUrl()); }

    @Override
    protected SManga mangaDetailsParse(Response response) {
        String[] fields = records(response).get(0);
        SManga manga = SManga.Companion.create();
        manga.setTitle(fields[0]);
        manga.setAuthor(fields[1]);
        manga.setDescription(fields[2]);
        manga.setStatus(Integer.parseInt(fields[3]));
        manga.setInitialized(true);
        return manga;
    }

    @Override protected Request chapterListRequest(SManga manga) { return get("/chapters/" + manga.getUrl()); }

    @Override
    protected List<SChapter> chapterListParse(Response response) {
        List<SChapter> chapters = new ArrayList<>();
        for (String[] fields : records(response)) {
            SChapter chapter = SChapter.Companion.create();
            chapter.setUrl(fields[0]);
            chapter.setName(fields[1]);
            chapter.setChapter_number(Float.parseFloat(fields[2]));
            chapter.setDate_upload(Long.parseLong(fields[3]));
            chapters.add(chapter);
        }
        return chapters;
    }

    @Override protected Request pageListRequest(SChapter chapter) { return get("/pages/" + chapter.getUrl()); }

    @Override
    protected List<Page> pageListParse(Response response) {
        List<Page> pages = new ArrayList<>();
        for (String[] fields : records(response)) {
            pages.add(new Page(pages.size(), "", fields[0], null));
        }
        return pages;
    }

    @Override protected String imageUrlParse(Response response) { throw new UnsupportedOperationException(); }
}

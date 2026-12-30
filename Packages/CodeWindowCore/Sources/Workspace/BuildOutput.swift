/// Folders that tools write. What a checker finds in them isn't yours to fix.
public enum BuildOutput {
    public static func contains(_ path: String) -> Bool {
        path.split(separator: "/").dropLast().contains { folder in
            folder.hasPrefix(".next") || ["node_modules", ".turbo", ".vercel", "coverage"].contains(String(folder))
        }
    }
}

import Foundation

/// The runner of a search on a server (ServerSearch.Runner): which listing the protocol gives to RemoteSearch.
enum ServerSearchRunner {
    /// SFTP lists over the shared connection (it takes many requests at once); FTP over a connection of
    /// its own, closed when the search ends, unless `shared` (the server refused a second one: the
    /// panels then wait for the search); S3 lists the keys below the folder page by page.
    static func make(scope: URL, shared: Bool) -> ServerSearch.Runner {
        let path = scope.path.isEmpty ? "/" : scope.path
        return { query, resume, cancel, update in
            let client: RemoteClient
            do { client = try RemoteSessions.client(for: scope) } catch {
                return RemoteSearch.notStarted(in: path, message: error.localizedDescription, resume: resume)
            }
            if let s3 = client as? S3Client {
                return RemoteSearch.runFlat(query: query, in: path, resume: resume, cancel: cancel,
                                            page: { try s3.listFlat(path, token: $0) }, update: update)
            }
            if let ftp = client as? FTPClient, !shared {
                let connection = FTPSearchConnection(owner: ftp)
                defer { connection.close() }
                return RemoteSearch.run(query: query, in: path, resume: resume, cancel: cancel, abandon: { connection.abandon() },
                                        list: { try connection.list($0) }, update: update)
            }
            if let sftp = client as? SFTPClient {
                // A listing given up on keeps its thread on the shared connection until the server
                // answers: at most `UnansweredListings.limit` of them, then the search stops.
                return RemoteSearch.run(query: query, in: path, resume: resume, cancel: cancel,
                                        list: { path in
                                            try UnansweredListings.shared.run(for: sftp) { try sftp.list(path, limit: SearchListing.maxEntries) }
                                        }, update: update)
            }
            return RemoteSearch.run(query: query, in: path, resume: resume, cancel: cancel, list: { try client.list($0) }, update: update)
        }
    }
}

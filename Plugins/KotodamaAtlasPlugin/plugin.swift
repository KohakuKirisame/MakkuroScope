// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import PackagePlugin

@main
struct KotodamaAtlasPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        let tool = try context.tool(named: "KotodamaAtlasTool")
        let pets = context.package.directoryURL.appending(path: "Sources/Kotodama/Pets")
        let names = try FileManager.default.contentsOfDirectory(atPath: pets.path)
        return names.filter { !$0.hasPrefix(".") }.sorted().map { id in
            let folder = pets.appending(path: id)
            let sheet = folder.appending(path: "spritesheet.png")
            let manifest = folder.appending(path: "pet.json")
            let output = context.pluginWorkDirectoryURL.appending(path: "Kotodama-\(id).lz4")
            return .buildCommand(displayName: "Pack Kotodama frames for \(id)", executable: tool.url,
                                 arguments: [folder.path, output.path],
                                 inputFiles: [sheet, manifest], outputFiles: [output])
        }
    }
}

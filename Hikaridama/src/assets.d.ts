declare module "*.sql?raw" {
	const content: string;
	export default content;
}
declare module "*.svg?url&no-inline" {
	const url: string;
	export default url;
}
